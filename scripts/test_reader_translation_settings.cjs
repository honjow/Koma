const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const crypto = require('node:crypto')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const base = path.resolve(__dirname, '../entry/src/main/ets')
function moduleFrom(relative, imports, globals = {}) {
  const exports = {}
  const js = ts.transpileModule(fs.readFileSync(path.join(base, relative), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020, experimentalDecorators: true },
  }).outputText
  new Function('exports', 'require', ...Object.keys(globals), js)(exports, name => {
    if (name.endsWith('/LlmModelRoutes')) return testModelRoutes
    if (name === '../SecureRandom') return moduleFrom('SecureRandom.ets', imports)
    if (name === '../Sha256') return moduleFrom('Sha256.ets', imports)
    if (!(name in imports)) throw new Error('Unexpected runtime dependency: ' + name)
    return imports[name]
  }, ...Object.values(globals))
  return exports
}
const testModelRoutes = moduleFrom('readerTranslation/model/LlmModelRoutes.ets', {
  '@kit.ArkData': {}, '../network/OpenAiEndpoint': moduleFrom('readerTranslation/network/OpenAiEndpoint.ets', {}),
})
function deferred() { let resolve; const promise = new Promise(r => { resolve = r }); return { promise, resolve } }

test('Real-ESRGAN model conversion closes the source even if the destination close fails', async () => {
  const input = fs.readFileSync(path.join(base, 'model/ReaderSuperResolutionModelService.ets'), 'utf8')
  const tree = ts.createSourceFile('model.ts', input, ts.ScriptTarget.Latest, true)
  const owner = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'ReaderSuperResolutionModelService')
  const method = owner.members.find(node => node.name?.text === 'createRealEsrganRuntimeModel').getText(tree)
  const code = ts.transpileModule(`class ReaderSuperResolutionModelService { ${method} }; exports.Subject = ReaderSuperResolutionModelService`, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const exports = {}, closed = [], removed = [], renamed = []; let opened = 0
  const fileIo = { OpenMode: { READ_ONLY: 1, READ_WRITE: 2, CREATE: 4, TRUNC: 8 },
    statSync: () => ({ size: 8 }), openSync: () => ({ fd: ++opened }),
    readSync: (_fd, _buffer, options) => options.length, writeSync: (_fd, _buffer, options) => options.length,
    closeSync: file => { closed.push(file.fd); if (file.fd === 2) throw Error('output close failed') },
    renameSync: (from, to) => { renamed.push([from, to]) } }
  new Function('exports', 'fileIo', 'REAL_ESRGAN_SOURCE_MODEL_BYTES', 'REAL_ESRGAN_MODEL_PREFIX_BYTES',
    'REAL_ESRGAN_RUNTIME_MODEL_BYTES', 'HASH_CHUNK_BYTES', 'REAL_ESRGAN_RUNTIME_MODEL_SHA256', 'validateReaderModelAsset', code)(
    exports, fileIo, 8, 2, 6, 3, 'expected-hash', async () => true)
  exports.Subject.removeIfExists = path => { removed.push(path) }
  await assert.rejects(exports.Subject.createRealEsrganRuntimeModel('/model'), /output close failed/)
  assert.deepEqual(closed, [2, 1])
  assert.deepEqual(removed, ['/model.runtime', '/model.runtime'])
  closed.length = 0; removed.length = 0; opened = 0
  fileIo.readSync = () => { throw Error('source read failed') }
  fileIo.closeSync = file => { closed.push(file.fd) }
  await assert.rejects(exports.Subject.createRealEsrganRuntimeModel('/model'), /source read failed/)
  assert.deepEqual(closed, [2, 1])
  assert.deepEqual(removed, ['/model.runtime', '/model.runtime'])
  closed.length = 0; removed.length = 0; opened = 0
  fileIo.readSync = (_fd, _buffer, options) => options.length
  await exports.Subject.createRealEsrganRuntimeModel('/model')
  assert.deepEqual(closed, [2, 1])
  assert.deepEqual(renamed, [['/model.runtime', '/model']])
})

test('a cache statistics toast failure does not turn a successful cache clear into a failed clear', async () => {
  const input = fs.readFileSync(path.join(base, 'components/KomaTranslationCacheRow.ets'), 'utf8')
    .replace('export struct KomaTranslationCacheRow', 'export class KomaTranslationCacheRow')
  const tree = ts.createSourceFile('cache.ts', input, ts.ScriptTarget.Latest, true)
  const owner = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'KomaTranslationCacheRow')
  const methods = ['showErrorToast', 'refresh', 'clear'].map(name => owner.members.find(node => node.name?.text === name).getText(tree)).join('\n')
  const code = ts.transpileModule(`export class Subject { ${methods} }`, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const exports = {}, prompts = []; let clears = 0, failClear = false
  new Function('exports', 'ComicTranslationRuntimeService', 'AppStrings', 'komaToastOptions', 'DiagnosticLogger', code)(
    exports, { clearGeneratedCache: async () => { clears++; if (failClear) throw Error('clear failed') },
      statGeneratedCache: async () => { throw Error('stat failed') } },
    { get: key => key }, options => options, { warn() {} })
  const subject = new exports.Subject()
  Object.assign(subject, { active: true, clearing: false, context: () => ({}),
    getUIContext: () => ({ getPromptAction: () => ({ showToast(options) { prompts.push(options.message); throw Error('toast unavailable') } }) }) })
  await assert.doesNotReject(subject.clear())
  assert.equal(clears, 1)
  assert.deepEqual(prompts, ['cache_stat_failed'])
  assert.equal(subject.clearing, false)
  prompts.length = 0; failClear = true
  await assert.doesNotReject(subject.clear())
  assert.deepEqual(prompts, ['cache_clear_failed'])
  assert.equal(subject.clearing, false)
})

test('successful translation model install is not reported as a download failure when toast fails', async () => {
  const input = fs.readFileSync(path.join(base, 'components/KomaTranslationSettingsContent.ets'), 'utf8')
    .replace('export struct KomaTranslationSettingsContent', 'export class KomaTranslationSettingsContent')
  const tree = ts.createSourceFile('settings.ts', input, ts.ScriptTarget.Latest, true)
  const owner = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'KomaTranslationSettingsContent')
  const methods = ['toast', 'downloadModels'].map(name => owner.members.find(node => node.name?.text === name).getText(tree)).join('\n')
  const code = ts.transpileModule(`export class Subject { ${methods} }`, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const exports = {}, prompts = [], events = []
  new Function('exports', 'ComicTranslationModelService', 'DiagnosticLogger', 't', 'komaToastOptions', code)(exports,
    { install: async () => { events.push('installed') }, isInstalled: async () => true },
    { warn() {} }, key => key, options => options)
  const subject = new exports.Subject()
  Object.assign(subject, { active: true, ready: true, lifetime: 1, modelDownloading: false, context: () => ({}),
    getUIContext: () => ({ getPromptAction: () => ({ showToast(options) { prompts.push(options.message); throw Error('toast unavailable') } }) }) })
  await assert.doesNotReject(subject.downloadModels())
  assert.deepEqual(events, ['installed'])
  assert.deepEqual(prompts, ['comic_local_detector_install_success'])
  assert.equal(subject.modelInstalled, true)
  assert.equal(subject.modelDownloading, false)
})

test('successful Codex login refreshes source state even if the success toast fails', async () => {
  const input = fs.readFileSync(path.join(base, 'components/KomaTranslationSourcesContent.ets'), 'utf8')
    .replace('export struct KomaTranslationSourcesContent', 'export class KomaTranslationSourcesContent')
  const tree = ts.createSourceFile('sources.ts', input, ts.ScriptTarget.Latest, true)
  const owner = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'KomaTranslationSourcesContent')
  const methods = ['toast', 'showToast', 'startCodexLogin']
    .map(name => owner.members.find(node => node.name?.text === name).getText(tree)).join('\n')
  const code = ts.transpileModule(`export class Subject { ${methods} }`, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const exports = {}, prompts = [], events = []; let failAuthorization = false
  new Function('exports', 'ExperimentalCodexOAuthService', 'DiagnosticLogger', 'AppStrings', 't', 'komaToastOptions', code)(
    exports, { requestDeviceCode: async () => ({ userCode: 'test-code', verificationUrl: 'https://example.invalid' }),
      completeSourceDeviceLogin: async () => { if (failAuthorization) throw Error('authorization failed'); events.push('authorized') } },
    { warn(_category, event) { if (event === 'codex_login_failed') events.push('logged') }, errorSummary: () => 'error' }, { format: key => key }, key => key, options => options)
  const subject = new exports.Subject()
  Object.assign(subject, { busy: false, codexLoginBusy: false, editorLifetime: 1,
    editing: { profile: { sourceProfileId: 'source', sourceRevision: 1 } }, saveSource: async () => true, editorCurrent: () => true,
    openCodexLoginPage() {}, context: () => ({}), load: async () => { events.push('sources') },
    loadCodexAccount: async () => { events.push('account') },
    getUIContext: () => ({ getPromptAction: () => ({ showToast(options) { prompts.push(options.message); throw Error('toast unavailable') } }) }) })
  await assert.doesNotReject(subject.startCodexLogin())
  assert.deepEqual(events, ['authorized', 'sources', 'account'])
  assert.deepEqual(prompts, ['comic_translation_codex_login_success'])
  assert.equal(subject.codexLoginBusy, false)
  prompts.length = 0; events.length = 0; failAuthorization = true
  await assert.doesNotReject(subject.startCodexLogin())
  assert.deepEqual(events, ['logged'])
  assert.deepEqual(prompts, ['comic_translation_codex_login_failed'])
  assert.equal(subject.codexLoginBusy, false)
  assert.equal(subject.codexUserCode, '')
})

function connectionEditorMethods(methods) {
  const sourceText = fs.readFileSync(path.join(base, 'components/KomaTranslationSourcesContent.ets'), 'utf8')
    .replace('export struct KomaTranslationSourcesContent', 'export class KomaTranslationSourcesContent')
  const ast = ts.createSourceFile('sources.ts', sourceText, ts.ScriptTarget.Latest, true)
  const owner = ast.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'KomaTranslationSourcesContent')
  return methods.map(name => owner.members.find(node => node.name?.text === name).getText(ast)).join('\n')
}

test('preset changes preserve the connection and alias but never transfer keys or pending model lookups', async () => {
  const profile = moduleFrom('readerTranslation/model/LlmSourceProfile.ets', { '@kit.ArkTS': {} })
  const source = moduleFrom('readerTranslation/KomaTranslationLlmSource.ets', {
    './model/LlmSourceProfile': profile, './services/LlmSourceProfileCodec': {}, './services/CodexOAuthTokenCodec': {},
  })
  const presets = moduleFrom('readerTranslation/model/LlmProviderPresets.ets', {
    '../network/OpenAiEndpoint': moduleFrom('readerTranslation/network/OpenAiEndpoint.ets', {}),
  })
  const methods = connectionEditorMethods(['chooseProvider', 'isCodexSource', 'isPreset', 'providerName',
    'presetName', 'edit', 'capability', 'stopProbe', 'resetQuota', 'resetCatalog', 'canSave', 'validDraft', 'saveSource', 'editorCurrent'])
  const code = ts.transpileModule(`export class Editor { ${methods} }`, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const output = {}
  let state = { llmSources: [] }
  const deps = { ...profile, ...source, ...presets,
    ...moduleFrom('readerTranslation/network/OpenAiEndpoint.ets', {}),
    ...moduleFrom('readerTranslation/services/LlmSourceProfileContract.ets', {
      '../model/LlmSourceProfile':profile, '../model/LlmProviderPresets':presets }),
    LlmCheckHistory: historyStore().api, LlmQuota: { supported: () => false }, LlmQuotaCache: {write: async () => {}, saveConnection: () => {}}, t: key => key, openKomaBlockingLoading: async () => () => {},
    KomaTranslationSettings: { load: async () => structuredClone(state), saveSources: async (_, next) => { state = next } } }
  new Function('exports', ...Object.keys(deps), code)(output, ...Object.values(deps))
  const editor = Object.assign(new output.Editor(), { editing: new source.KomaTranslationLlmSource(),
    active: true, probes: new Map(), editorShown: true, editorLifetime: 1, catalogGeneration: 1, providerPending: true, load: async () => {}, context: () => ({}),
    getUIContext: () => ({ getFocusController: () => ({ clearFocus() {} }) }) })
  editor.editing.profile.sourceProfileId = 'one'
  editor.editing.profile.sourceRevision = 1
  assert.equal(editor.canSave(), false)
  editor.chooseProvider(presets.findLlmProviderPreset('deepseek'))
  editor.edit('key', 'local-only')
  assert.equal(await editor.saveSource(false), true)
  assert.equal(state.llmSources[0].profile.displayName, 'DeepSeek')
  editor.edit('name', '  个人  ')
  editor.editing.profile.disabledModelIds = ['blocked']
  editor.catalogModels = ['old']
  editor.chooseProvider(presets.findLlmProviderPreset('deepseek'))
  assert.equal(editor.editing.apiKey, 'local-only')
  editor.chooseProvider(presets.findLlmProviderPreset('openai'))
  assert.equal(editor.editing.apiKey, '')
  assert.equal(editor.canSave(), false)
  assert.deepEqual(editor.catalogModels, [])
  assert.equal(editor.editing.profile.capabilities.responses, true)
  editor.edit('key', 'other-local')
  assert.equal(await editor.saveSource(false), true)
  assert.equal(state.llmSources.length, 1)
  assert.equal(state.llmSources[0].profile.displayName, '个人')
  assert.equal(state.llmSources[0].profile.sourceProfileId, 'one')
  assert.deepEqual(state.llmSources[0].profile.disabledModelIds, ['blocked'])
  editor.chooseProvider()
  assert.equal(editor.editing.profile.baseUrl, '')
  assert.equal(editor.editing.apiKey, '')
  editor.capability('responses',true)
  assert.equal(editor.editing.profile.capabilities.imageInput,false)
  editor.capability('image-input',true)
  editor.capability('responses',false)
  assert.equal(profile.supportsMangaTranslation(editor.editing.profile,true),true)
  editor.capability('image-input',false)
  assert.equal(profile.supportsMangaTranslation(editor.editing.profile,true),false)
  assert.equal(profile.supportsMangaTranslation(editor.editing.profile,false),true)
  editor.savedConnection = false
  editor.chooseProvider(presets.findLlmProviderPreset('glm-cn'))
  assert.equal(testModelRoutes.LlmModelRoutes.generation(editor.editing.profile, 'glm-4.7').baseUrl,
    'https://open.bigmodel.cn/api/v1')
  assert.equal(editor.editing.apiKey, '')
})

test('an in-flight source save or deletion retains its original identity after leaving the editor', async () => {
  const methods = ['saveSource', 'deleteSource', 'stopProbe', 'resetQuota', 'editorCurrent', 'canSave', 'isPreset']
  const executable = ts.transpileModule(`class Editor { ${connectionEditorMethods(methods)} }; exports.Editor = Editor`, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const profile = id => ({ profile: { sourceProfileId: id, displayName: id, providerPresetId: '', sourceRevision: 1 } })
  for (const action of ['saveSource', 'deleteSource']) {
    const gate = deferred(), output = {}, cleared = []; let saved, closed = false
    new Function('exports', 'KomaTranslationSettings', 'ComicTranslationCodexUsageService',
      'openKomaBlockingLoading', 't', 'LlmQuotaCache', 'LlmCheckHistory', executable)(output,
      { load: () => gate.promise, saveSources: async (_context, next) => { saved = structuredClone(next) } },
      { clearCachedSource: async (_context, id) => { cleared.push(id) } },
      async () => () => {}, key => key, { write: async () => {}, saveConnection: () => {} }, historyStore().api)
    const editor = new output.Editor()
    editor.probes = new Map()
    editor.validDraft = () => true
    editor.active = true; editor.editorShown = true; editor.editorLifetime = 1; editor.busy = false; editor.savedConnection = true
    editor.editing = { ...profile('original'), copy: () => profile('original') }
    editor.context = () => ({}); editor.load = async () => {}; editor.toast = () => assert.fail('unexpected error')
    editor.getUIContext = () => ({})
    editor.closeEditor = () => { closed = true }
    const pending = editor[action]()
    editor.editing = profile('next-editor'); editor.editorLifetime = 2
    gate.resolve({ llmSources: [profile('original'), profile('next-editor')] })
    await pending
    assert.equal(closed, false, 'a completed old operation must not close a different editor')
    assert.equal(saved.llmSources.find(item => item.profile.sourceProfileId === 'next-editor').profile.sourceRevision, 1)
    assert.equal(saved.llmSources.some(item => item.profile.sourceProfileId === 'original'), action === 'saveSource')
    assert.deepEqual(cleared, action === 'deleteSource' ? ['original'] : [])
  }
})

test('model verification reads real files on a worker and still rejects missing, truncated and corrupt assets', async () => {
  const { Worker } = require('node:worker_threads')
  const directory = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'koma-model-verify-'))
  const filename = path.join(directory, 'model.bin')
  const bytes = crypto.randomBytes(600013) // Multiple chunks, including a non-aligned final chunk.
  fs.writeFileSync(filename, bytes)
  const digest = crypto.createHash('sha256').update(bytes).digest('hex')
  const compiled = ts.transpileModule(fs.readFileSync(path.join(base, 'model/ReaderModelAssetValidation.ets'), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const imageCompiled = ts.transpileModule(fs.readFileSync(path.join(base, 'model/ReaderImageFileIdentity.ets'), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const sha = ts.transpileModule(fs.readFileSync(path.join(base, 'Sha256.ets'), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  let workerReads = 0
  const runOnWorker = (fn, ...args) => new Promise((resolve, reject) => {
    const worker = new Worker(`
      const { parentPort, workerData, threadId } = require('node:worker_threads')
      const fs = require('node:fs'), crypto = require('node:crypto'), output = {}
      let reads = 0
      const io = { OpenMode: { READ_ONLY: 0 }, openSync: p => ({ fd: fs.openSync(p, 'r') }),
        statSync: fd => {
          const stat = fs.fstatSync(fd), precise = fs.fstatSync(fd, { bigint: true })
          return Object.assign(stat, { mtimeNs: precise.mtimeNs, ctimeNs: precise.ctimeNs })
        }, closeSync: file => fs.closeSync(file.fd),
        readSync: (fd, bytes, options) => {
          reads++
          return fs.readSync(fd, new Uint8Array(bytes), 0, options.length, null)
        } }
      const nativeCrypto = { createMd() { const md = crypto.createHash('sha256'); return {
        updateSync({ data }) { md.update(data) }, digestSync() { return { data: new Uint8Array(md.digest()) } } } } }
      const sha = {}
      new Function('exports', 'require', workerData.sha)(sha, () => ({ cryptoFramework: nativeCrypto }))
      new Function('exports', 'require', workerData.compiled)(output, name =>
        name === '@kit.CoreFileKit' ? { fileIo: io } : name === '../Sha256' ? sha : {})
      parentPort.postMessage({ threadId, valid: output[workerData.method](...workerData.args), reads })
    `, { eval: true, workerData: { sha, compiled: fn.name === 'readerImageFileSha256Worker' ? imageCompiled : compiled, method: fn.name, args } })
    worker.once('error', reject)
    worker.once('message', result => { assert.notEqual(result.threadId, 0); workerReads += result.reads; resolve(result.valid) })
  })
  const taskpool = { execute: runOnWorker }
  const validation = moduleFrom('model/ReaderModelAssetValidation.ets', {
    '@kit.ArkTS': { taskpool },
    '@kit.CoreFileKit': { fileIo: new Proxy({}, { get() { throw new Error('UI-thread model I/O') } }) },
    '@kit.CryptoArchitectureKit': { cryptoFramework: new Proxy({}, { get() { throw new Error('UI-thread model hashing') } }) },
  })
  try {
    assert.equal(await validation.validateReaderModelAsset(filename, bytes.length, digest), true)
    assert.equal(await validation.validateReaderModelAsset(filename, bytes.length - 1, digest), false)
    assert.equal(await validation.validateReaderModelAsset(filename, bytes.length, '0'.repeat(64)), false)
    assert.equal(await validation.validateReaderModelAsset(filename + '.missing', bytes.length, digest), false)
    const installed = path.join(directory, 'installed.bin')
    fs.writeFileSync(installed, bytes)
    assert.equal(await validation.validateReaderModelAsset(installed, bytes.length, digest, true), true)
    const firstReadCount = workerReads
    assert.equal(await validation.validateReaderModelAsset(installed, bytes.length, digest, true), true)
    assert.equal(workerReads, firstReadCount)
    taskpool.execute = async () => { throw Error('worker unavailable') }
    await assert.rejects(validation.validateReaderModelAsset(installed, bytes.length, digest, true), /worker unavailable/)
    taskpool.execute = runOnWorker
    assert.equal(await validation.validateReaderModelAsset(installed, bytes.length, digest, true), true)
    assert.ok(workerReads > firstReadCount)
    const retriedReads = workerReads
    fs.writeFileSync(installed, Buffer.alloc(bytes.length))
    assert.equal(await validation.validateReaderModelAsset(installed, bytes.length, digest, true), false)
    assert.ok(workerReads > retriedReads)
    const originalIdentity = moduleFrom('model/ReaderImageFileIdentity.ets', {
      '@kit.ArkTS': { taskpool: { execute: runOnWorker } },
      '@kit.CoreFileKit': { fileIo: new Proxy({}, { get() { throw new Error('UI-thread original-file read') } }) },
      '@kit.CryptoArchitectureKit': {},
    })
    assert.equal(await originalIdentity.readerImageFileSha256(filename), digest)
    await assert.rejects(originalIdentity.readerImageFileSha256(filename + '.missing'), /ENOENT/)
    const pair = path.join(directory, 'reader-super-resolution-models/fixture')
    fs.mkdirSync(pair, { recursive: true })
    fs.writeFileSync(path.join(pair, 'param'), bytes)
    fs.writeFileSync(path.join(pair, 'model'), bytes)
    const definition = { id: 'fixture', directoryName: 'fixture', paramFileName: 'param', modelFileName: 'model',
      paramBytes: bytes.length, modelBytes: bytes.length, paramSha256: digest, modelSha256: digest,
      acceleratedModelFileName: '', acceleratedModelBytes: 0, installStrategy: 'direct', downloadBytes: () => bytes.length * 2 }
    const sr = moduleFrom('model/ReaderSuperResolutionModelService.ets', {
      '@kit.ArkTS': {}, '@kit.BasicServicesKit': {}, '@kit.CoreFileKit': {},
      '../membership/MembershipService': { appMembership: { hasProAccess: () => true } },
      '../diagnostics/DiagnosticLogger': {}, './ReaderModelAssetDownload': {},
      './ReaderModelAssetValidation': validation, '../state/ReaderModeState': {},
      './ReaderSuperResolutionModelRegistry': { ReaderSuperResolutionModelRegistry: { find: () => definition },
        ReaderSuperResolutionInstallStrategy: { REAL_ESRGAN_X2PLUS_COMPAT: 'compat' } },
    }).ReaderSuperResolutionModelService
    const context = { filesDir: directory }
    assert.equal(await sr.isInstalled(context, 'fixture'), true)
    assert.equal(await sr.remainingDownloadBytes(context, 'fixture'), 0)
    assert.ok(await sr.pathsIfReady(context, 'fixture'))
    fs.writeFileSync(path.join(pair, 'model'), Buffer.alloc(bytes.length))
    assert.equal(await sr.isInstalled(context, 'fixture'), false)
    assert.equal(await sr.pathsIfReady(context, 'fixture'), null)
    assert.equal(await sr.remainingDownloadBytes(context, 'fixture'), bytes.length * 2)
  } finally { fs.rmSync(directory, { recursive: true, force: true }) }
})

test('late model verification cannot resurrect paths after removal and readiness remains cached', async () => {
  let calls = 0
  const release = deferred()
  const model = moduleFrom('readerTranslation/services/ComicTranslationModelService.ets', {
    '@kit.CoreFileKit': { fileIo: { accessSync: () => false } },
    '../../diagnostics/DiagnosticLogger': { DiagnosticLogger: {} },
    '../../model/ReaderModelAssetDownload': {},
    '../../model/ReaderModelAssetValidation': { async validateReaderModelAsset() { calls++; await release.promise; return true } },
  }).ComicTranslationModelService
  const context = { filesDir: '/owned/models' }
  const pending = model.pathsIfReady(context)
  assert.equal(calls, 1)
  model.remove(context)
  release.resolve()
  assert.equal(await pending, null)
  const after = calls
  assert.equal(await model.isInstalled(context), false)
  assert.equal(calls, after, 'Removal must stay authoritative after the old worker finishes')
  const other = { filesDir: '/owned/other' }
  assert.ok(await model.pathsIfReady(other))
  const warmed = calls
  assert.ok(await model.pathsIfReady(other))
  assert.equal(calls, warmed, 'A warm readiness lookup must not hash the model again')
})

test('translation configuration serializes reads with atomic secure writes and recovers a rejected save', async () => {
  const assets = new Map(); let fail = false, nonce = 0
  const reached = deferred(), release = deferred()
  const state = { revision: 0 }
  const tags = Object.fromEntries(['ALIAS', 'SECRET', 'RETURN_TYPE', 'RETURN_LIMIT', 'ACCESSIBILITY', 'CONFLICT_RESOLUTION'].map(k => [k, k]))
  const profile = moduleFrom('readerTranslation/model/LlmSourceProfile.ets', { '@kit.ArkTS': {} })
  const contract = moduleFrom('readerTranslation/services/LlmSourceProfileContract.ets', {
    '../model/LlmProviderPresets': moduleFrom('readerTranslation/model/LlmProviderPresets.ets', {
      '../network/OpenAiEndpoint': moduleFrom('readerTranslation/network/OpenAiEndpoint.ets', {}),
    }),
    '../model/LlmSourceProfile': profile })
  const codec = moduleFrom('readerTranslation/services/LlmSourceProfileCodec.ets', {
    '../model/LlmProviderPresets': moduleFrom('readerTranslation/model/LlmProviderPresets.ets', {
      '../network/OpenAiEndpoint': moduleFrom('readerTranslation/network/OpenAiEndpoint.ets', {}),
    }),
    '../model/LlmSourceProfile': profile, './LlmSourceProfileContract': contract,
  })
  const oauth = moduleFrom('readerTranslation/model/CodexOAuth.ets', {})
  const tokenCodec = moduleFrom('readerTranslation/services/CodexOAuthTokenCodec.ets', { '../model/CodexOAuth': oauth })
  const source = moduleFrom('readerTranslation/KomaTranslationLlmSource.ets', {
    './model/LlmSourceProfile': profile, './services/LlmSourceProfileCodec': codec,
    './services/CodexOAuthTokenCodec': tokenCodec,
  })
  const settings = moduleFrom('readerTranslation/KomaTranslationSettings.ets', {
    './settings/KoharuServerEndpoint': moduleFrom('readerTranslation/settings/KoharuServerEndpoint.ets', {}),
    './KomaTranslationLlmSource': source, './model/LlmSourceProfile': profile,
    './services/CodexOAuthTokenCodec': tokenCodec, './services/LlmSourceProfileContract': contract,
    '@kit.AssetStoreKit': { asset: { Tag: tags, ReturnType: { ALL: 1 }, Accessibility: { DEVICE_FIRST_UNLOCKED: 1 }, ConflictResolution: { OVERWRITE: 1 },
      async query(attrs) { const payload = assets.get(Buffer.from(attrs.get(tags.ALIAS)).toString('utf8')); return payload ? [new Map([[tags.SECRET, payload]])] : [] },
      async add(attrs) {
        reached.resolve(); await release.promise
        if (fail) throw new Error('native write rejected')
        assert.ok(attrs.get(tags.SECRET).byteLength <= 1024, 'Native SECRET limit from Huawei asset-js-add')
        assets.set(Buffer.from(attrs.get(tags.ALIAS)).toString('utf8'), attrs.get(tags.SECRET).slice())
      },
      async remove(attrs) { assets.delete(Buffer.from(attrs.get(tags.ALIAS)).toString('utf8')) },
    } },
    '@kit.CryptoArchitectureKit': { cryptoFramework: {
      createMd() { const digest = crypto.createHash('sha256'); return { updateSync({data}) { digest.update(data) }, digestSync() { return { data: new Uint8Array(digest.digest()) } } } },
      createRandom() { return { generateRandomSync(length) { return { data: new Uint8Array(length).fill(++nonce) } } } },
    } },
    '@kit.ArkUI': { AppStorageV2: { connect() { return state } } },
    '@kit.ArkTS': { buffer: { from(value, encoding) {
      const buf = Buffer.from(value, encoding)
      return { buffer: Uint8Array.from(buf).buffer, toString: codec => buf.toString(codec) }
    } } },
  }, { ObservedV2: value => value, Trace: () => {} })
  const Store = settings.KomaTranslationSettings, Snapshot = settings.KomaTranslationSettingsSnapshot
  const before = await Store.load({})
  assert.equal(before.configured(), false)
  assert.equal(before.targetLanguage, 'zh-CN')
  const next = new Snapshot(); next.targetLanguage = 'en'
  const write = Store.save({}, next)
  await reached.promise
  let completedBeforeCommit = false
  const during = Store.load({}).then(value => { completedBeforeCommit = true; return value })
  await Promise.resolve()
  assert.equal(completedBeforeCommit, false, 'No read may overtake the pending native write')
  release.resolve(); await write
  const committed = await during
  assert.equal(committed.targetLanguage, 'en')
  assert.ok(committed.revision > 0)
  Store.assertRevision(committed.revision)
  assert.throws(() => Store.assertRevision(committed.revision - 1), /configuration_changed/)
  fail = true
  const rejected = committed.copy(); rejected.targetLanguage = 'ja'
  await assert.rejects(Store.save({}, rejected), /configuration_write_failed/)
  assert.equal((await Store.load({})).targetLanguage, 'en')
  fail = false
  const restored = committed.copy(); restored.targetLanguage = 'zh-CN'
  await Store.save({}, restored)
  assert.equal((await Store.load({})).targetLanguage, 'zh-CN')
  // A real platform limit, not the old single-record mock, defines the storage boundary.
  const long = restored.copy(); long.apiKey = 'k'.repeat(4096)
  await Store.save({}, long)
  assert.equal((await Store.load({})).apiKey, long.apiKey)
  const rootKey = 'koma.reader.translation.configuration.v1'
  const current = JSON.parse(Buffer.from(assets.get(rootKey)).toString('utf8'))
  assert.equal(assets.size, current.chunks + 1, 'Superseded encrypted chunks are retired after commit')
  assets.delete(rootKey + '.chunk.' + current.id + '.0')
  await assert.rejects(Store.load({}), /configuration_invalid/, 'An incomplete configuration must never publish defaults')
  // The real legacy inline schema must migrate the selected API without losing the independent Torii credential.
  assets.clear()
  assets.set(rootKey, new Uint8Array(Buffer.from(JSON.stringify({ apiBaseUrl: 'https://provider.example/v1',
    apiKey: 'legacy-api', apiModel: 'legacy-model', toriiApiKey: 'existing-torii', revision: 1 }))))
  const migrated = await Store.load({})
  assert.equal(migrated.textSource().apiKey, 'legacy-api')
  assert.equal(migrated.toriiApiKey, 'existing-torii')
  assert.equal(migrated.apiModel, 'legacy-model')
  await Store.save({}, migrated)
  const loaded = await Store.load({})
  assert.equal(loaded.textConfigured(), true)
  const custom = loaded.llmSources[0].profile
  assert.equal(custom.providerPresetId, '')
  custom.disabledModelIds.push(loaded.apiModel)
  await Store.saveSources({}, loaded)
  const denied = await Store.load({})
  assert.equal(denied.apiModel, 'legacy-model')
  assert.equal(denied.textConfigured(), false)
  assert.equal(denied.sourceProfileId, loaded.sourceProfileId)
  custom.disabledModelIds = []
  await Store.saveSources({}, loaded)
  assert.equal((await Store.load({})).textConfigured(), true)
  // A saved custom model must keep its Chat-only route after restarting the
  // process, but an edited credential must not inherit a previous catalog.
  const routing = testModelRoutes.LlmModelRoutes
  custom.capabilities.chatCompletions = true
  loaded.apiModel = 'deepseek/deepseek-v4-flash-fast'
  loaded.multimodal = false
  routing.observe(routing.scope(custom), [
    { id: loaded.apiModel, supported_endpoints: ['/chat/completions'], architecture: {input_modalities:['text']} },
    { id:'unselected', supported_endpoints:['/batches'] },
  ])
  await Store.save({}, loaded)
  routing.tables.clear()
  const cold = await Store.load({})
  const profileAfterRestart = cold.textSource().profile
  assert.equal(routing.api(profileAfterRestart, cold.apiModel),'chat')
  assert.equal(routing.acceptsImage(profileAfterRestart, cold.apiModel),false)
  assert.equal(routing.api(profileAfterRestart,'unselected'),'responses')
  assert.ok(!JSON.stringify(cold).includes('selectedRoutes'))
  cold.textSource().apiKey = 'another-key'
  await Store.saveSources({}, cold)
  routing.tables.clear()
  const different = (await Store.load({})).textSource().profile
  assert.equal(routing.api(different,loaded.apiModel),'responses')
  assert.equal(routing.acceptsImage(different,loaded.apiModel),true)
  custom.baseUrl = 'https://api.deepseek.com'
  await Store.saveSources({}, loaded)
  assert.equal((await Store.load({})).llmSources[0].profile.providerPresetId, '')
  custom.providerPresetId = 'deepseek'
  await Store.saveSources({}, loaded)
  assert.equal((await Store.load({})).llmSources[0].profile.providerPresetId, 'deepseek')
  custom.baseUrl = 'https://other.example'
  assert.throws(() => contract.LlmSourceProfileContract.validateProfile(custom), /preset/)
  loaded.llmSources = []
  await Store.save({}, loaded)
  assert.equal((await Store.load({})).textConfigured(), false, 'Deleting the bound source cannot fall back to legacy API fields')
  const codex = new source.KomaTranslationLlmSource()
  codex.profile.sourceProfileId = 'fixture-codex'
  codex.profile.displayName = 'Fixture Codex'
  codex.profile.sourceType = profile.LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL
  codex.profile.sourceRevision = 1
  codex.profile.capabilities.responses = true
  codex.profile.capabilities.imageInput = true
  const configuration = await Store.load({})
  configuration.llmSources = [codex]
  configuration.sourceProfileId = codex.profile.sourceProfileId
  await Store.save({}, configuration)
  const tokens = new oauth.CodexOAuthTokenSet()
  tokens.accessToken = 'fixture-access'
  tokens.refreshToken = 'fixture-refresh'
  tokens.accountId = 'fixture-account'
  await Store.updateSourceTokens({}, codex.profile.sourceProfileId, tokens)
  const staleForm = await Store.load({})
  const loginRevision = staleForm.revision
  const rotated = tokens.copy(); rotated.accessToken = 'fixture-access-2'; rotated.refreshToken = 'fixture-refresh-2'
  await Store.updateSourceTokens({}, codex.profile.sourceProfileId, rotated, tokens.refreshToken)
  assert.equal((await Store.load({})).revision, loginRevision, 'Automatic refresh must not cancel its own Reader request')
  await Store.save({}, staleForm)
  assert.equal(tokenCodec.CodexOAuthTokenCodec.parse((await Store.load({})).textSource().codexTokens).refreshToken,
    rotated.refreshToken, 'A stale settings form must not roll back a rotated credential')
  const oldConsumerForm = staleForm.copy(); oldConsumerForm.llmSources = []
  await Store.saveConfiguration({}, oldConsumerForm)
  assert.equal((await Store.load({})).llmSources.length, 1,
    'A consumer page retained before source creation must not erase the source registry')
  assert.equal(tokenCodec.CodexOAuthTokenCodec.parse((await Store.load({})).textSource().codexTokens).refreshToken,
    rotated.refreshToken)
  const renameDraft = staleForm.copy()
  const editedSource = renameDraft.textSource()
  editedSource.codexTokens = '' // The source editor omits tokens from its draft.
  editedSource.profile.displayName = 'Renamed Codex'
  editedSource.profile.sourceRevision += 1
  await Store.saveSources({}, renameDraft)
  const reopened = (await Store.load({})).textSource()
  assert.equal(reopened.profile.sourceProfileId, codex.profile.sourceProfileId)
  assert.equal(reopened.profile.displayName, 'Renamed Codex')
  assert.deepEqual(tokenCodec.CodexOAuthTokenCodec.parse(reopened.codexTokens), rotated,
    'Renaming a source must preserve its latest stored credential')
  assert.equal(reopened.profile.accountIdentityHash, staleForm.textSource().profile.accountIdentityHash)
  assert.equal(reopened.profile.sourceRevision, editedSource.profile.sourceRevision)

  const beforeLogout = await Store.load({})
  await Store.updateSourceTokens({}, codex.profile.sourceProfileId, null)
  await Store.saveSources({}, beforeLogout)
  const signedOut = (await Store.load({})).textSource()
  assert.equal(signedOut.codexTokens, '', 'A stale source save must not restore credentials cleared by logout')
  assert.equal(signedOut.profile.accountIdentityHash, '')
  assert.equal(signedOut.profile.sourceRevision, beforeLogout.textSource().profile.sourceRevision + 1)

  const removed = await Store.load({}); removed.llmSources = []
  await Store.save({}, removed)
  await assert.rejects(Store.updateSourceTokens({}, codex.profile.sourceProfileId, rotated, tokens.refreshToken), /no longer exists/)
  await Store.saveConfiguration({}, staleForm)
  assert.equal((await Store.load({})).llmSources.length, 0,
    'A retained consumer page must not resurrect a source removed in the manager')
  assert.equal((await Store.load({})).toriiApiKey, 'existing-torii')

  const original = await Store.load({})
  const alternate = original.copy()
  alternate.otherConfigurations.push(alternate.configuration())
  const koharu = new settings.KomaTranslationConfiguration()
  Object.assign(koharu, { configurationId: 'test-koharu', configurationName: 'Koharu LAN',
    route: 'koharu_whole_page', koharuUrl: 'http://192.0.2.7:8080', targetLanguage: 'en' })
  alternate.applyConfiguration(koharu)
  await Store.saveConfiguration({}, alternate, original.configurationIdentity())
  await assert.rejects(Store.saveConfiguration({}, original, original.configurationIdentity()), /configurations_changed/)
  const selected = await Store.load({})
  assert.equal(selected.koharuUrl, koharu.koharuUrl)
  assert.equal(selected.targetLanguage, 'en')
  assert.equal(selected.toriiApiKey, '')
  const beforeSwitch = selected.configurationIdentity()
  assert.equal(selected.selectConfiguration('default'), true)
  await Store.saveConfiguration({}, selected, beforeSwitch)
  await Store.saveSources({}, original)
  const switched = await Store.load({})
  assert.equal(switched.configurationId, 'default')
  assert.equal(switched.toriiApiKey, 'existing-torii')
  assert.equal(switched.otherConfigurations[0].koharuUrl, koharu.koharuUrl)

  // Old wire data has no route field. A failed commit or a late click cannot opt it in.
  const glm = new source.KomaTranslationLlmSource()
  glm.apiKey = 'offline-test'
  Object.assign(glm.profile, { providerPresetId: 'glm-cn', baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
    sourceProfileId: 'glm-one', displayName: 'Old', sourceRevision: 1, disabledModelIds: ['glm-5'] })
  glm.profile.capabilities.chatCompletions = true
  const other = glm.copy()
  other.profile.sourceProfileId = 'glm-two'
  other.apiKey = 'second'
  switched.llmSources = [glm, other]
  switched.sourceProfileId = 'glm-one'
  switched.apiModel = 'glm-5.4'
  await Store.save({}, switched)
  const legacy = await Store.load({})
  const first = legacy.textSource().profile
  const change = (expected, check = () => true) => Store.switchGlmGeneral(expected, 'glm-5.4', check)
  const rename = legacy.copy()
  rename.textSource().profile.displayName = 'Renamed'
  rename.textSource().profile.sourceRevision++
  await Store.saveSources({}, rename)
  assert.equal(await change(first), false)
  const saved = await Store.load({})
  const old = saved.textSource().profile
  assert.equal(routing.api(old, saved.apiModel), 'chat')
  assert.equal(await Store.switchGlmGeneral(old, 'glm-5', () => true), false)
  fail = true
  await assert.rejects(change(old), /write_failed/)
  fail = false
  let valid = true
  await assert.rejects(change(old, () => { const was = valid; valid = false; return was }), /write_failed/)
  assert.equal((await Store.load({})).revision, saved.revision)
  assert.deepEqual(await Promise.all([change(old), change(old)]), [true, false])
  await assert.rejects(Store.saveSources({}, saved), /configuration_changed/)
  const reopenedGlm = await Store.load({})
  assert.equal(routing.api(reopenedGlm.textSource().profile, 'glm-5.4'), 'responses')
  assert.equal(reopenedGlm.configurationIdentity(), saved.configurationIdentity())
  assert.equal(reopenedGlm.textSource().apiKey, 'offline-test')
  assert.equal(reopenedGlm.textSource().profile.displayName, 'Renamed')
  assert.deepEqual(reopenedGlm.textSource().profile.disabledModelIds, ['glm-5'])
  assert.deepEqual(reopenedGlm.llmSources[1], saved.llmSources[1])

  // The editor opened before the switch, then loaded the latest registry before replacing its row.
  const retained = saved.textSource().copy()
  retained.profile.displayName = 'Late rename'
  retained.profile.sourceRevision = reopenedGlm.textSource().profile.sourceRevision + 1
  reopenedGlm.llmSources[0] = retained
  await Store.saveSources({}, reopenedGlm)
  const renamed = await Store.load({})
  assert.equal(renamed.textSource().profile.displayName, 'Late rename')
  assert.equal(routing.api(renamed.textSource().profile, renamed.apiModel), 'responses')
  assert.deepEqual(renamed.llmSources[1], saved.llmSources[1])

  // Both editors read before the other connection opted in. Only the overlapping row conflicts.
  const edit = renamed.copy()
  const a = edit.llmSources[0].profile, b = renamed.llmSources[1].profile
  const renameA = { id: a.sourceProfileId, revision: a.sourceRevision }
  a.displayName = 'Independent'
  a.sourceRevision++
  const [changed] = await Promise.all([change(b), Store.saveSources({}, edit, renameA)])
  assert.equal(changed, true)
  await assert.rejects(Store.saveSources({}, edit, { id: b.sourceProfileId, revision: b.sourceRevision }),
    /configuration_changed/)
  const parallel = await Store.load({})
  assert.equal(parallel.textSource().profile.displayName, 'Independent')
  assert.equal(parallel.llmSources[1].profile.glmGeneral, true)
  assert.equal(parallel.llmSources[1].apiKey, 'second')
  assert.equal(parallel.configurationIdentity(), saved.configurationIdentity())
  assert.equal(parallel.textSource().apiKey, 'offline-test')

  await Store.save({}, beforeLogout)
  // Exercise login/logout through the editor and the actual secure writer. Substitute only
  // device authorization, platform UI and quota I/O. Never lend the editor a stored token.
  const secrets = moduleFrom('readerTranslation/services/LlmSourceSecretStore.ets', {
    '../KomaTranslationSettings': settings, './CodexOAuthTokenCodec': tokenCodec,
  }).LlmSourceSecretStore
  const endpoints = moduleFrom('readerTranslation/network/OpenAiEndpoint.ets', {})
  const presets = moduleFrom('readerTranslation/model/LlmProviderPresets.ets', { '../network/OpenAiEndpoint': endpoints })
  const methods = connectionEditorMethods(['open','load','saveSource','deleteSource','editorCurrent','isCodexSource',
    'startCodexLogin','logoutCodex','isPreset','chooseProvider','edit','validDraft','canSave','presetName','providerName',
    'resetQuota','resetCatalog','stopProbe','hasQuota'])
  const deps = { ...source, ...profile, ...contract, ...endpoints, ...presets, KomaTranslationSettings: Store,
    LlmSourceSecretStore: secrets, LlmCheckHistory: historyStore().api, t: key => key,
    ExperimentalCodexOAuthService: { requestDeviceCode: async () => ({}),
      completeSourceDeviceLogin: (context, id) => secrets.saveCodexTokens(context, id, tokens) },
    LlmQuota: { supported: () => false }, LlmQuotaCache: { write: async () => {}, saveConnection() {} },
    ComicTranslationCodexUsageService: { clearCachedSource: async () => {} }, openKomaBlockingLoading: async () => () => {} }
  const code = ts.transpileModule(`class Editor { ${methods} }`, { compilerOptions: { target: ts.ScriptTarget.ES2020 } }).outputText
  const Editor = new Function(...Object.keys(deps), code + ';return Editor')(...Object.values(deps))
  const openEditor = async () => {
    const form = Object.assign(new Editor(), { active: true, editorLifetime: 0, probes: new Map(), context: () => ({}),
      titleAction: { page: 'connection', refresh() {} }, openCodexLoginPage() {}, loadCodexAccount: async () => {},
      getUIContext: () => ({ getFocusController: () => ({ clearFocus() {} }) }), closeEditor() {}, toast() {} })
    await form.load()
    form.open(form.settings.textSource())
    return form
  }
  const form = await openEditor()
  await form.startCodexLogin()
  assert.ok((await Store.load({})).textSource().codexTokens)
  form.edit('name', 'After login')
  assert.equal(await form.saveSource(false), true)
  const staleEditor = await openEditor()
  await form.logoutCodex()
  form.edit('name', 'After logout')
  form.editing.profile.disabledModelIds = ['disabled-model']
  assert.equal(await form.saveSource(false), true)
  staleEditor.edit('name', 'Other draft')
  assert.equal(await staleEditor.saveSource(false), false)
  await staleEditor.deleteSource()
  const kept = (await Store.load({})).textSource()
  assert.equal(kept.profile.displayName, 'After logout')
  assert.equal(kept.profile.modelDisabled('disabled-model'), true)
  await form.startCodexLogin()
  await form.logoutCodex()
  assert.equal((await Store.load({})).textSource().codexTokens, '')
  form.chooseProvider(presets.findLlmProviderPreset('glm-cn'))
  assert.equal(form.editing.apiKey, '')
  form.edit('key', 'new-local')
  assert.equal(form.validDraft(), true)
  assert.equal(await form.saveSource(false), true, 'logout then switch to GLM in the same editor')
  const changedProvider = (await Store.load({})).textSource()
  assert.equal(changedProvider.apiKey, 'new-local')
  assert.equal(changedProvider.codexTokens, '')
  assert.equal(changedProvider.profile.accountIdentityHash, '')
  form.chooseProvider(undefined, true)
  assert.equal(form.editing.apiKey, '')
  await form.startCodexLogin()
  assert.ok((await Store.load({})).textSource().codexTokens)
  await form.logoutCodex()
  await form.deleteSource()
  assert.equal((await Store.load({})).textSource(), null)
})

test('model no-progress failure destroys transport and removes only its incomplete file', async () => {
  const timers = new Map(); let timerId = 0, destroyed = 0; const removed = [], writes = []
  let onData, onRequest
  const started = deferred()
  const download = moduleFrom('model/ReaderModelAssetDownload.ets', {
    '@kit.NetworkKit': { http: { RequestMethod: { GET: 'GET' }, createHttp() { return {
      on(name, fn) { if (name === 'dataReceive') onData = fn },
      requestInStream() { started.resolve(); return new Promise(resolve => { onRequest = resolve }) },
      destroy() { destroyed++ },
    } } } },
    '@kit.CoreFileKit': { fileIo: { OpenMode: { WRITE_ONLY: 1, CREATE: 2, TRUNC: 4 }, openSync() { return { fd: 10 } },
      writeSync(fd, chunk, options) { writes.push([fd, chunk.byteLength, options.offset]); return chunk.byteLength },
      closeSync() {}, unlinkSync(file) { removed.push(file) },
    } },
  }, { setTimeout(fn) { const id = ++timerId; timers.set(id, fn); return id }, clearTimeout(id) { timers.delete(id) } })
  const task = download.ReaderModelAssetDownload.download('https://models.example/asset', '/owned/asset.part', () => {}, 15000, 60000, '*/*', 1, 2700000)
  await started.promise
  onData(new Uint8Array(8).buffer)
  assert.deepEqual(writes, [[10, 8, 0]])
  assert.equal(timers.size, 1)
  const expire = [...timers.values()][0]; expire()
  await assert.rejects(task, /download_stalled/)
  assert.deepEqual(removed, ['/owned/asset.part'])
  assert.ok(destroyed >= 1)
  assert.equal(timers.size, 0)
  onRequest(200)
})

test('model download removes its temporary file and reports a close failure', async () => {
  for (const [status, closeFailure] of [[200, new Error('close failed')], [503, new Error('close failed')], [200, undefined]]) {
    const removed = []
    let onData
    const download = moduleFrom('model/ReaderModelAssetDownload.ets', {
      '@kit.NetworkKit': { http: { RequestMethod: { GET: 'GET' }, createHttp() { return {
        on(name, fn) { if (name === 'dataReceive') onData = fn },
        requestInStream() { onData(new Uint8Array(8).buffer); return Promise.resolve(status) },
        destroy() {},
      } } } },
      '@kit.CoreFileKit': { fileIo: { OpenMode: { WRITE_ONLY: 1, CREATE: 2, TRUNC: 4 }, openSync() { return { fd: 10 } },
        writeSync(_fd, bytes) { return bytes.byteLength }, closeSync() { throw closeFailure },
        unlinkSync(file) { removed.push(file) },
      } },
    })
    let rejected = false
    try {
      await download.ReaderModelAssetDownload.download('https://models.example/asset', '/owned/asset.part',
        () => {}, 15000, 60000, '*/*', 1, 2700000)
    } catch (error) { rejected = true; assert.equal(error, closeFailure) }
    assert.equal(rejected, true)
    assert.deepEqual(removed, ['/owned/asset.part'])
  }
})

test('changed configuration prevents text, Torii and MTU login transports from starting requests', async () => {
  let revision = 8, requests = 0
  const guard = { KomaTranslationSettings: { assertRevision(expected) {
    if (expected !== revision) throw new Error('reader_translation_configuration_changed')
  } } }
  const http = { AxiosHttpClient: {
    requestText() { requests++; return Promise.resolve({ statusCode: 200, body: '{}' }) },
    requestBinaryWithBody() { requests++; return Promise.resolve({ statusCode: 200, bytes: null }) },
  } }
  const cases = [
    ['ComicResponsesPageAnalyzer', 'DefaultComicResponsesHttpTransport', 'requestText'],
    ['ToriiWholePageRenderBackend', 'DefaultToriiWholePageTransport', 'post'],
    ['MangaTranslatorUiSessionService', 'DefaultMangaTranslatorUiSessionTransport', 'requestText'],
  ]
  let accepted
  for (const [file, exported, method] of cases) {
    const output = ts.transpileModule(fs.readFileSync(path.join(base, 'readerTranslation/services', file + '.ets'), 'utf8'), {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
    }).outputText
    const mod = {}
    new Function('exports', 'require', output)(mod, name => name.includes('KomaTranslationSettings') ? guard : name.includes('AxiosHttpClient') ? http : {})
    const transport = new mod[exported](7)
    const invoke = () => method === 'post' ? transport.post({}) : transport.requestText('https://provider.example', 'POST', {}, '{}', 1000, 1000)
    await assert.rejects(Promise.resolve().then(invoke), /configuration_changed/)
    assert.equal(requests, 0)
    if (method === 'requestText') accepted = invoke
  }
  revision = 7
  await accepted()
  assert.equal(requests, 1)
})

// Regression: the original fallback-only policy never admitted preloaded
// enhancement work. Run the production host policy against the real Kit policy.
test('enhancement without configured translation admits future-page processing and keeps disabled reading idle', () => {
  const raw = process.env.KOMA_POLICY_BEFORE === '1'
    ? require('node:child_process').execFileSync('git', ['show', '85eac652:entry/src/main/ets/readerLab/KomaReaderLabPage.ets'], {cwd:path.resolve(__dirname,'..'),encoding:'utf8'})
    : fs.readFileSync(path.join(base,'readerLab/KomaReaderLabPage.ets'),'utf8')
  const tree=ts.createSourceFile('host',raw.replace('export struct KomaReaderLabPage','export class KomaReaderLabPage'),ts.ScriptTarget.Latest,true)
  const owner=tree.statements.find(n=>ts.isClassDeclaration(n)&&n.name?.text==='KomaReaderLabPage')
  const method=owner.members.find(n=>n.name?.text==='translationPolicy').getText(tree)
  class Preference { constructor(variant='default',identity=''){this.variant=variant;this.identity=identity} }
  const policyExports={}
  new Function('exports','require',ts.transpileModule(fs.readFileSync(path.resolve(__dirname,'../third_party/reader-kit/reader-ui/src/main/ets/ReaderVariantPolicy.ets'),'utf8'),
    {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText)(policyExports,()=>({ReaderVariantPreference:Preference}))
  const exports={}
  new Function('exports','ReaderVariantPolicy',ts.transpileModule(`export class Host {${method}}`,
    {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText)(exports,policyExports.ReaderVariantPolicy)
  const host=new exports.Host()
  Object.assign(host,{membership:{hasProAccess:()=>true},
    translationSettings:{configured:()=>false},enhancementPreference:()=>new Preference('enhanced','model-v1')})
  const enabled=host.translationPolicy()
  assert.equal(enabled.supportsProcessing(),true)
  const future=enabled.processingPreference({sourceIndex:4,copy(){return this}},false)
  assert.deepEqual([future.variant,future.identity],['enhanced','model-v1'])
  host.enhancementPreference=()=>new Preference()
  assert.equal(host.translationPolicy().supportsProcessing(),false)
})

test('漫画翻译按连接和模型选择协议，Chat 图文保序，拒答或截断不改协议重发', async () => {
  const paths = moduleFrom('readerTranslation/network/OpenAiEndpoint.ets', {})
  const { LLM_PROVIDER_PRESETS } = moduleFrom('readerTranslation/model/LlmProviderPresets.ets', {
    '../network/OpenAiEndpoint': paths,
  })
  const { LlmModelRoutes: routes } = moduleFrom('readerTranslation/model/LlmModelRoutes.ets',
    { '@kit.ArkData': {}, '../network/OpenAiEndpoint': paths })
  const p = id => {
    const preset = LLM_PROVIDER_PRESETS.find(x => x.id === id)
    return { providerPresetId: id, baseUrl: preset.baseUrl, capabilities: { ...preset, chatCompletions: true } }
  }
  for (const id of ['glm-cn','zai','gemini','kimi','siliconflow']) assert.equal(routes.api(p(id), ''), 'chat')
  for (const id of ['deepseek','openai','openrouter']) assert.equal(routes.api(p(id), ''), 'responses')
  assert.equal(routes.acceptsImage(p('deepseek'), 'deepseek-v4-pro'), false)
  // Only the protocol and input fields from the two real public catalogs are retained.
  routes.observe('command-code', [
    {id:'deepseek/deepseek-v4-flash-fast', supported_endpoints:['/chat/completions']},
    {id:'gpt-6-astra', supported_endpoints:['/chat/completions','/responses']},
    {id:'claude-sonnet-5-6', supported_endpoints:['/messages']},
  ])
  routes.observe('opencode-go', [
    {id:'grok-4.7', api:{responses:{}}},
    {id:'minimax-m4', api:{'chat-completions':{},messages:{}},modalities:{input:['text','image/jpeg']}},
  ])
  // OpenRouter's 2026-12-25 public list includes 94 batch-only entries.
  routes.observe('openrouter', [
    {id:'anthropic/claude-opus-5.6:batch', endpoints:['/api/v1/batches']},
    {id:'tencent/hy4.1-flash', endpoints:['/api/v1/chat/completions','/api/v1/responses']},
  ])
  assert.equal(routes.api(p('openrouter'),'anthropic/claude-opus-5.6:batch'),'')
  assert.equal(routes.api(p('openrouter'),'tencent/hy4.1-flash'),'responses')
  assert.equal(routes.api(p('command-code'),'deepseek/deepseek-v4-flash-fast'),'chat')
  assert.equal(routes.api(p('command-code'),'gpt-6-astra'),'responses')
  assert.equal(routes.api(p('command-code'),'claude-sonnet-5-6'),'')
  assert.equal(routes.api(p('opencode-go'),'grok-4.7'),'responses')
  assert.equal(routes.api(p('opencode-go'),'minimax-m4'),'chat')
  assert.ok(routes.acceptsImage(p('opencode-go'),'minimax-m4'))
  const custom = {providerPresetId:'',baseUrl:'https://example.test/path',capabilities:{chatCompletions:true,imageInput:true}}
  const other = {...custom}
  routes.bind(custom,'one')
  routes.bind(other,'two')
  routes.observe(routes.scope(custom),[
    {id:'amazon/ergo-1.0:batch',endpoints:['/api/v1/batches']},
    {id:'aion-labs/aion-3.0',architecture:{input_modalities:['text']}},
    {id:'amazon/nova-lite-v1',architecture:{input_modalities:['text','image']}},
  ])
  assert.equal(routes.api(custom,'amazon/ergo-1.0:batch'),'')
  assert.equal(routes.api(other,'amazon/ergo-1.0:batch'),'chat')
  assert.equal(routes.acceptsImage(custom,'aion-labs/aion-3.0'),false)
  assert.equal(routes.acceptsImage(other,'aion-labs/aion-3.0'),true)
  assert.equal(routes.acceptsImage(custom,'amazon/nova-lite-v1'),true)
  const load = (name, imports = {}) => {
    const js = ts.transpileModule(fs.readFileSync(path.join(base, 'readerTranslation/services', name+'.ets'),'utf8'),
      { compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020} }).outputText
    const out = {}
    new Function('exports','require',js)(out,id=>imports[id] || {})
    return out
  }
  const { ComicResponsesCallConfig, ComicResponsesProviderCore } = load('ComicResponsesPageAnalyzer', {
    '../network/OpenAiEndpoint':paths, '../constants/TranslationHttpIdentity':{TranslationHttpIdentity:{USER_AGENT:'test'}},
    './ComicResponsesProtocol':load('ComicResponsesProtocol',{'./ResponsesTextProtocol':load('ResponsesTextProtocol')}),
  })
  const config = Object.assign(new ComicResponsesCallConfig(), {
    baseUrl:'https://example.test/gateway/chat/completions?api-version=preview', accessToken:'local', model:'x',
    chat:true, reasoningEffort:'low',
  })
  const calls = []
  let reply = {choices:[{message:{content:'{"ok":true}'},finish_reason:'stop'}]}
  const client = new ComicResponsesProviderCore({async requestText(url,method,headers,body) {
    calls.push({url,method,body:JSON.parse(body)})
    return {statusCode:200,body:JSON.stringify(reply)}
  }})
  assert.equal(await client.requestJson('text','',config),'{"ok":true}')
  assert.equal(calls[0].url,config.baseUrl)
  assert.deepEqual(calls[0].body.messages,[{role:'user',content:'text'}])
  assert.equal(calls[0].body.reasoning_effort,'low')
  const page='data:image/webp;base64,QQ==', crop='data:image/webp;base64,Qg=='
  await client.requestJson('translate',page,config,[{label:'block',imageDataUrl:crop}])
  assert.deepEqual(calls[1].body.messages[0].content,[
    {type:'text',text:'translate'}, {type:'image_url',image_url:{url:page,detail:'high'}},
    {type:'text',text:'block'}, {type:'image_url',image_url:{url:crop,detail:'high'}},
  ])
  for (const choice of [{message:{content:'{}'},finish_reason:'length'},{message:{content:'{}',refusal:'no'}}]) {
    reply={choices:[choice]}
    await assert.rejects(client.requestJson('text','',config),/protocol/)
  }
  config.chat=false
  config.baseUrl='https://example.test/gateway'
  reply={output:[{type:'message',content:[{type:'output_text',text:'{"ok":true}'}]}]}
  assert.equal(await client.requestJson('text','',config),'{"ok":true}')
  assert.equal(calls.length,5)
  assert.equal(calls[4].url,config.baseUrl+'/responses')
  assert.equal(calls[4].body.input[0].content[0].text,'text')
})

test('custom translation services accept user-configured HTTP and HTTPS endpoints', async () => {
  const load = (name, dependencies) => {
    const code = ts.transpileModule(fs.readFileSync(path.join(base, 'readerTranslation/services', name + '.ets'), 'utf8'), {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
    }).outputText
    const exported = {}
    new Function('exports', 'require', code)(exported, id => dependencies[id] || {})
    return exported
  }
  const requests = []
  const transport = { async requestText(url) { requests.push(url); return { statusCode: 200, body: '{"data":[{"id":"model"}]}' } } }
  const settings = { llmSources: [{ profile: { sourceProfileId: 'qa', sourceType: 'api',
    capabilities: { modelCatalog: true }, baseUrl: 'http://192.168.1.20:8080/v1' }, apiKey: 'test' }] }
  const openAiEndpoint = moduleFrom('readerTranslation/network/OpenAiEndpoint.ets', {})
  const catalog = load('ComicTranslationModelCatalogService', {
    '../model/LlmModelRoutes': testModelRoutes,
    '../network/OpenAiEndpoint': openAiEndpoint,
    '../KomaTranslationSettings': { KomaTranslationSettings: { load: async () => settings } },
    '../constants/TranslationHttpIdentity': { TranslationHttpIdentity: { USER_AGENT: 'test' } },
  }).ComicTranslationModelCatalogService
  assert.deepEqual(await catalog.fetchSource({}, 'qa', transport), ['model'])
  assert.equal(requests[0], 'http://192.168.1.20:8080/v1/models')
  const responses = load('ComicResponsesPageAnalyzer', {
    '../network/OpenAiEndpoint': openAiEndpoint,
    '../constants/TranslationHttpIdentity': { TranslationHttpIdentity: { USER_AGENT: 'test' } },
    './ComicResponsesProtocol': { ComicResponsesProtocol: { extractAssistantJson: () => '{}' } },
  })
  const config = new responses.ComicResponsesCallConfig()
  Object.assign(config, { baseUrl: 'http://192.168.1.20:8080/v1', accessToken: 'test', model: 'model' })
  assert.equal(await new responses.ComicResponsesProviderCore(transport).requestJson('test', '', config), '{}')
  assert.equal(requests[1], 'http://192.168.1.20:8080/v1/responses')
  const provider = new responses.ComicResponsesProviderCore(transport)
  const endpoints = [
    ['https://ark.cn-beijing.volces.com/api/v3', '/api/v3/models', '/api/v3/responses'],
    ['https://generativelanguage.googleapis.com/v1beta/openai/', '/v1beta/openai/models', '/v1beta/openai/responses'],
    ['http://localhost:8080', '/models', '/responses'],
    ['https://api.example.test/gateway/responses?api-version=preview',
      '/gateway/models?api-version=preview', '/gateway/responses?api-version=preview'],
    // A custom root must remain literal, even on the official hostname.
    ['https://api.openai.com', '/models', '/responses'],
    [openAiEndpoint.OPENAI_DEFAULT_BASE_URL, '/v1/models', '/v1/responses'],
  ]
  for (const [baseUrl, modelsPath, responsesPath] of endpoints) {
    const { origin } = new URL(baseUrl)
    settings.llmSources[0].profile.baseUrl = baseUrl
    config.baseUrl = baseUrl
    requests.length = 0
    assert.deepEqual(await catalog.fetchSource({}, 'qa', transport), ['model'])
    assert.equal(await provider.requestJson('test', '', config), '{}')
    assert.deepEqual(requests, [origin + modelsPath, origin + responsesPath])
  }
  settings.llmSources[0].profile.baseUrl = 'https://api.example.test/gateway/models?api-version=preview'
  assert.deepEqual(await catalog.fetchSource({}, 'qa', transport), ['model'])
  assert.equal(requests.at(-1), settings.llmSources[0].profile.baseUrl)
  settings.llmSources[0].profile.baseUrl = 'https://open.bigmodel.cn/api/paas/v4/chat/completions'
  assert.deepEqual(await catalog.fetchSource({}, 'qa', transport), ['model'])
  assert.equal(requests.at(-1), 'https://open.bigmodel.cn/api/paas/v4/models')
  settings.llmSources[0].profile.baseUrl = 'https://opencode.ai/inference/go/openai/v1'
  assert.deepEqual(await catalog.fetchSource({}, 'qa', transport), ['model'])
  assert.equal(requests.at(-1), 'https://opencode.ai/inference/go/v1/models')
  // The public Go catalog returns 401 for an empty Bearer header and 200 without it.
  for (const key of ['', '   ', 'test', ' test ']) {
    settings.llmSources[0].apiKey = key
    await catalog.fetchSource({}, 'qa', { async requestText(url, method, headers) {
      assert.equal(headers.Authorization, key.trim() ? 'Bearer test' : undefined)
      return transport.requestText(url)
    } })
  }
  const mtu = load('MangaTranslatorUiWholePageBackend', {
    '@kit.ArkTS': { util: { TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value) } } } },
    '../../Sha256': { sha256Hex: () => 'fixture' },
    './MangaTranslatorUiSessionService': {
      MangaTranslatorUiSessionRequest: class {},
      DefaultMangaTranslatorUiSessionProvider: class {},
    },
  }).MangaTranslatorUiWholePageBackend
  for (const url of ['http://translator.local:5000', 'https://translator.example']) {
    assert.equal(new mtu({}, url, 'qa', 'test-secret', 0).session.baseUrl, url)
  }
  assert.throws(() => new mtu({}, 'ftp://translator.example', '', '', 0), /invalid/)
})

test('connection checks distinguish credentials, public catalogs and one deliberate model request', async () => {
  const endpoints = moduleFrom('readerTranslation/network/OpenAiEndpoint.ets', {})
  const profile = moduleFrom('readerTranslation/model/LlmSourceProfile.ets', { '@kit.ArkTS': {} })
  const presets = moduleFrom('readerTranslation/model/LlmProviderPresets.ets', { '../network/OpenAiEndpoint': endpoints })
  const contract = moduleFrom('readerTranslation/services/LlmSourceProfileContract.ets', {
    '../model/LlmSourceProfile': profile, '../model/LlmProviderPresets': presets,
  })
  const transport = moduleFrom('readerTranslation/services/LlmProbeTransport.ets',{'@kit.NetworkKit':{}})
  const quota = moduleFrom('readerTranslation/services/LlmQuota.ets', {
    '../model/LlmSourceProfile':profile, '../model/LlmProviderPresets':presets,
    './LlmProbeTransport': transport, '../constants/TranslationHttpIdentity': {TranslationHttpIdentity:{}},
  })
  const { LlmConnectionCheck } = moduleFrom('readerTranslation/services/LlmConnectionCheck.ets', {
    './LlmProbeTransport':transport, './LlmQuota':quota,
    '@kit.NetworkKit': {}, '@kit.ArkTS': { util: { generateRandomUUID: () => 'session' } },
    '../model/LlmSourceProfile': profile, '../model/LlmProviderPresets': presets,
    '../network/OpenAiEndpoint': endpoints, '../constants/TranslationHttpIdentity': { TranslationHttpIdentity: {} },
    './ResponsesTextProtocol': moduleFrom('readerTranslation/services/ResponsesTextProtocol.ets', {}),
    './LlmSourceProfileContract': contract,
  })
  const probe = new LlmConnectionCheck()
  const p = new profile.LlmSourceProfile()
  const draft = { profile: p, apiKey: '' }
  const requests = []
  let reply = { statusCode: 200, body: '{"data":[{"id":"m"}]}' }
  const run = (model = '') => probe.run(draft, model, { async send(req) { requests.push(req); return reply } })
  const use = id => {
    const preset = presets.findLlmProviderPreset(id)
    Object.assign(p, { providerPresetId: id, baseUrl: preset.baseUrl })
    Object.assign(p.capabilities, { modelCatalog: preset.modelCatalog, chatCompletions: true, responses: preset.responses })
  }
  use('deepseek')
  assert.equal(await run(), 'missing')
  draft.apiKey = 'local-only'
  p.baseUrl = 'https://other.example'
  assert.equal(await run(), 'invalid')
  assert.equal(requests.length, 0)
  use('deepseek')
  reply.body = '{"is_available":false}'
  assert.equal(await run(), 'low')
  assert.equal(requests[0].url, 'https://api.deepseek.com/user/balance')
  assert.equal(requests[0].body, '')
  assert.equal(requests[0].headers.Authorization, 'Bearer local-only')
  use('openrouter')
  reply.body = '{"data":{"label":"name","usage":0}}'
  assert.equal(await run(), 'verified')
  assert.equal(requests.at(-1).url, 'https://openrouter.ai/api/v1/key')
  // A public list accepts a missing key on both gateways. Credential checks
  // must use the protected account route; a list response there is invalid.
  const accounts = [
    ['command-code','https://api.commandcode.ai/alpha/billing/credits',{credits:{monthlyCredits:0}}],
    ['opencode-go','https://opencode.ai/inference/go/v1/usage',{usage:{rolling:{percent:0}}}],
    ['kimi','https://api.moonshot.cn/v1/users/me/balance',{data:{available_balance:0}}],
    ['glm-cn','https://open.bigmodel.cn/api/paas/v4/users/me/balance',{balanceInfo:{balance:0}}],
    ['zai','https://api.z.ai/api/monitor/usage/quota/limit',{code:200,success:true,data:{limits:[{type:'TOKENS_LIMIT',percentage:50}]}}],
    ['gemini','https://generativelanguage.googleapis.com/v1beta/models',{models:[{name:'models/gemini-2.5-flash'}]}]
  ]
  const catalogs = [['openai','https://api.openai.com/v1/models'],['siliconflow','https://api.siliconflow.cn/v1/models']]
  assert.deepEqual(new Set(presets.LLM_PROVIDER_PRESETS.map(p=>p.id)),
    new Set(['deepseek','openrouter',...accounts.map(a=>a[0]),...catalogs.map(a=>a[0])]))
  for (const [id,url,payload] of accounts) {
    use(id)
    reply = {statusCode:200,body:JSON.stringify(payload)}
    assert.equal(await run(),'verified',id)
    const req = requests.at(-1)
    assert.equal(req.url,url)
    assert.equal(req.body,'')
    assert.equal(req.headers.Authorization,id==='gemini'?undefined:'Bearer local-only')
    assert.equal(req.headers['x-goog-api-key'],id==='gemini'?'local-only':undefined)
    reply.body = '{"data":[{"id":"m"}]}'
    assert.notEqual(await run(),'verified',id)
    const start = requests.length
    reply = {statusCode:401,body:''}
    assert.equal(await run(),'auth',id)
    assert.equal(requests.length,start+1)
  }
  use('glm-cn')
  p.glmGeneral = true
  reply = { statusCode: 200, body: '{"output":[{"type":"message","content":[{"type":"output_text","text":"OK"}]}]}' }
  assert.equal(await run('glm-4.7'), 'model')
  assert.equal(requests.at(-1).url, 'https://open.bigmodel.cn/api/v1/responses')
  assert.equal(JSON.parse(requests.at(-1).body).model, 'glm-4.7')
  p.disabledModelIds = ['glm-4.7']
  const beforeBlocked = requests.length
  assert.equal(await run('glm-4.7'), 'invalid')
  assert.equal(requests.length, beforeBlocked)
  for (const error of [{code:1001,success:false},{error:{code:'1003'}}]) {
    const sent = requests.length
    reply = {statusCode:403, body:JSON.stringify(error)}
    assert.equal(await run(),'auth')
    assert.equal(requests.length,sent+1)
  }
  const fallback=[]
  const result = await probe.run(draft,'',{async send(req){
    fallback.push(req)
    if (req.url.endsWith('/balance')) return {statusCode:403,body:''}
    return req.headers.Authorization ? {statusCode:200,body:'{"data":[{"id":"glm"}]}'} : {statusCode:401,body:''}
  }})
  assert.equal(result,'verified')
  assert.deepEqual(fallback.map(r=>r.url),['https://open.bigmodel.cn/api/paas/v4/users/me/balance',
    'https://open.bigmodel.cn/api/paas/v4/models','https://open.bigmodel.cn/api/paas/v4/models'])
  delete p.glmGeneral
  use('gemini')
  reply = {statusCode:400,body:'{"error":{"details":[{"reason":"API_KEY_INVALID"}]}}'}
  assert.equal(await run(),'auth')
  use('zai')
  reply = {statusCode:200,body:'{"code":1001,"success":false}'}
  assert.equal(await run(),'auth')
  reply = {statusCode:200,body:'{"code":401,"data":{"limits":[{"type":"TOKENS_LIMIT","percentage":50}]}}'}
  assert.equal(await run(),'auth')
  reply={statusCode:200,body:'{"code":200,"data":{"limits":[{"type":"TOKENS_LIMIT","percentage":102}]}}'}
  assert.equal(await run(),'verified')
  use('openrouter')
  for (const [fields, expected] of [[{disabled:true},'denied'],[{limit_remaining:0},'balance'],
    [{limit_remaining:null},'verified'],[{label:''},'unexpected']]) {
    reply={statusCode:200,body:JSON.stringify({data:{label:'name',usage:1,...fields}})}
    assert.equal(await run(),expected)
  }
  use('command-code')
  for (const [status, value] of [[401,'auth'],[402,'balance'],[403,'denied'],[404,'route'],[429,'rate'],[500,'server']]) {
    reply = {statusCode:status,body:'do not echo local-only'}
    assert.equal(await run(),value)
  }
  const list = {statusCode:200,body:'{"data":[{"id":"m"}]}'}
  for (const [id,url] of [...catalogs,['','https://custom.example/root/models?q=abc']]) {
    if (id) use(id)
    else Object.assign(p,{providerPresetId:'',baseUrl:'https://custom.example/root/chat/completions?q=abc'})
    const pair=[]
    const auth = async status=>probe.run(draft,'',{async send(req){
      pair.push(req)
      return req.headers.Authorization ? list : {statusCode:status,body:list.body}
    }})
    assert.equal(await auth(401),'verified')
    assert.equal(await auth(200),'public')
    assert.equal(await auth(429),'public')
    assert.deepEqual(pair.map(r=>r.headers.Authorization),Array(3).fill(['Bearer local-only',undefined]).flat())
    assert.ok(pair.every(r=>r.url===url && r.body===''))
    reply={statusCode:200,body:'{"data":[]}'}
    assert.equal(await run(),'emptylist')
  }
  draft.apiKey=''
  reply=list
  const start=requests.length
  assert.equal(await run(),'public')
  assert.equal(requests.length,start+1)
  draft.apiKey='local-only'
  p.providerPresetId = ''
  p.capabilities.modelCatalog = false
  const before = requests.length
  assert.equal(await run(), 'manual')
  use('glm-cn')
  p.disabledModelIds = ['m']
  assert.equal(await run('m'), 'invalid')
  assert.equal(requests.length, before)
  reply = { statusCode: 200, body: '{"choices":[{"message":{"content":"OK"}}]}' }
  assert.equal(await run('allowed'), 'model')
  assert.equal(requests.length, before + 1)
  assert.equal(requests.at(-1).url, 'https://open.bigmodel.cn/api/paas/v4/chat/completions')
  assert.deepEqual(JSON.parse(requests.at(-1).body).messages, [{ role: 'user', content: 'Reply only with OK.' }])
  use('openai')
  assert.equal(await run('allowed'), 'empty')
  reply.body = '{"output":[{"type":"message","content":[{"type":"output_text","text":"OK"}]}]}'
  assert.equal(await run('allowed'), 'model')
  assert.equal(requests.at(-1).url, 'https://api.openai.com/v1/responses')
  assert.equal(JSON.parse(requests.at(-1).body).store, false)
  p.providerPresetId = ''
  p.baseUrl = 'https://custom.example/proxy/chat/completions'
  reply.body = '<html>Login required</html>'
  assert.equal(await run(), 'unexpected')
  assert.equal(requests.at(-1).url, 'https://custom.example/proxy/models')
})

test('only a live same-connection account request can be shared with quota refresh', async () => {
  const calls = []
  const http = { RequestMethod:{GET:'GET',POST:'POST'}, HttpDataType:{STRING:'text'}, createHttp:()=>{
    const wait=deferred()
    const call = {wait,closed:0}
    calls.push(call)
    return { request:(url,options)=>{call.options=options;return wait.promise},destroy:()=>{call.closed++} }
  }}
  const {NetworkProbe} = moduleFrom('readerTranslation/services/LlmProbeTransport.ets',{'@kit.NetworkKit':{http}})
  const get = {accountId:'a',url:'https://example.test/usage',headers:{Authorization:'Bearer one'},body:''}
  const check = new NetworkProbe()
  const a = check.send(get)
  const b = new NetworkProbe().send(get)
  assert.equal(calls.length,1)
  check.cancel()
  assert.equal(calls[0].closed,0)
  const c = new NetworkProbe().send({...get,accountId:'b'})
  const d = new NetworkProbe().send({...get,headers:{Authorization:'Bearer two'}})
  assert.equal(calls.length,3)
  for (const call of calls) {
    assert.equal(call.options.usingCache,false)
    assert.equal(call.options.maxRedirects,0)
    call.wait.resolve({responseCode:200,result:'{}'})
  }
  await Promise.all([a,b,c,d])
  assert.deepEqual(calls.map(c=>c.closed),[1,1,1])
  const fresh = check.send(get)
  assert.equal(calls.length,4)
  calls[3].wait.resolve({responseCode:401,result:''})
  assert.equal((await fresh).statusCode,401)
  // Independently close two overlapping operations even on the same transport.
  const w = check.send(get)
  const z = check.send({...get, accountId:'b'})
  calls[4].wait.resolve({responseCode:200,result:'{}'})
  await w
  assert.equal(calls[4].closed,1)
  check.cancel()
  assert.equal(calls[5].closed,1)
  calls[5].wait.resolve({responseCode:401,result:''})
  await z
  assert.equal(calls[5].closed,1)
})

test('Codex session checks join live usage only, reject stale account completions and never use a cached success', async () => {
  const methods = connectionEditorMethods(['refreshCodexUsage','requestCodexUsage','editorCurrent'])
  const code = ts.transpileModule('class Editor { '+methods+' }; return Editor', {
    compilerOptions:{target:ts.ScriptTarget.ES2020}
  }).outputText
  const requests=[], saved=[]
  const usage = {fetchSource(){const job=deferred();requests.push(job);return job.promise},
    async saveCachedSource(_ctx,id,account,value){saved.push([id,account,value])}}
  const profile = moduleFrom('readerTranslation/model/LlmSourceProfile.ets', { '@kit.ArkTS': {} })
  const codexServiceMod = moduleFrom('readerTranslation/services/ComicTranslationCodexUsageService.ets', {
    '@kit.AbilityKit': {}, '@kit.ArkData': {},
    '../KomaTranslationSettings': { KomaTranslationSettings: { async load() { return {
      llmSources: [{ profile: { sourceProfileId: 'my-id', sourceType: profile.LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL,
        capabilities: { usage: true } } }] } } } },
    '../KomaTranslationLlmSource': {},
    '../../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn() {} } },
    '../model/CodexOAuth': {}, '../model/LlmSourceProfile': profile,
    '../network/AxiosHttpClient': {},
    './ExperimentalCodexOAuthService': { ExperimentalCodexOAuthService: {
      async usableSourceTokens() { return { accessToken: 'tok', accountId: 'original' } } } },
    './LlmSourceSecretStore': {},
  })
  const { CodexUsageHttpError, ComicTranslationCodexUsageService } = codexServiceMod
  const Editor = new Function('ComicTranslationCodexUsageService','CodexUsageHttpError','DiagnosticLogger','t',code)(
    usage,CodexUsageHttpError,{warn(){}},k=>k)
  const editor = Object.assign(new Editor(), {active:true, editorLifetime:1,editorShown:true,
    editing:{profile:{sourceProfileId:'my-id'}}, context:()=>({}),codexConnected:true,
    codexAccountId:'original',codexUsage:{planType:'cached'}})
  const first=editor.refreshCodexUsage()
  assert.equal(editor.refreshCodexUsage(),first)
  requests[0].resolve({planType:'current'})
  assert.equal(await first,'account')
  assert.equal(editor.codexUsage.planType,'current')
  const pending=editor.refreshCodexUsage()
  requests[1].resolve(Promise.reject(Error('401')))
  assert.equal(await pending,'login')
  assert.equal(editor.quotaError,'unavailable')
  assert.equal(editor.codexUsage.planType,'current')
  for (const [status,expected] of [[401,'auth'],[429,'rate'],[403,'denied']]) {
    const thrown = await ComicTranslationCodexUsageService.fetchSource({}, 'my-id', {
      async requestText() { return { statusCode: status, body: '' } } }).catch(e => e)
    assert.ok(thrown instanceof CodexUsageHttpError)
    assert.equal(thrown.statusCode, status)
    const job=editor.refreshCodexUsage()
    requests[requests.length-1].resolve(Promise.reject(thrown))
    assert.equal(await job,'login')
    assert.equal(editor.quotaError,expected)
  }
  const stale=editor.refreshCodexUsage()
  editor.codexAccountId='other'
  requests[requests.length-1].resolve({planType:'previous'})
  assert.equal(await stale,'invalid')
  assert.equal(saved.length,1)
  assert.equal(editor.codexUsageRefreshing,false)
})

test('quota requests stay on the chosen preset and partial usage survives a missing wallet', async () => {
  const endpoints = moduleFrom('readerTranslation/network/OpenAiEndpoint.ets', {})
  const profile = moduleFrom('readerTranslation/model/LlmSourceProfile.ets', { '@kit.ArkTS': {} })
  const presets = moduleFrom('readerTranslation/model/LlmProviderPresets.ets', { '../network/OpenAiEndpoint': endpoints })
  const { LlmQuota, parseQuota, quotaUsedPercent } = moduleFrom('readerTranslation/services/LlmQuota.ets', {
    '../model/LlmSourceProfile': profile, '../model/LlmProviderPresets': presets,
    './LlmProbeTransport':moduleFrom('readerTranslation/services/LlmProbeTransport.ets',{'@kit.NetworkKit':{}}),
    '../constants/TranslationHttpIdentity':{TranslationHttpIdentity:{}},
  })
  const p = new profile.LlmSourceProfile()
  const draft = {profile:p, apiKey:'local-only'}
  const requests = []
  const transport = { async send(req) {
    requests.push(req)
    if (req.url.endsWith('/balance')) return {statusCode:403, body:''}
    return {statusCode:200,body:JSON.stringify({data:{limits:[
      {type:'CREDIT_LIMIT',unit:3,number:5,percentage:42},
      {type:'TOKENS_LIMIT',unit:6,number:1,percentage:100,nextResetTime:1800000000000},
    ]}})}
  }}
  p.providerPresetId='glm-cn'
  p.baseUrl='https://example.org'
  await assert.rejects(new LlmQuota().query(draft,transport))
  assert.equal(requests.length,0)
  p.baseUrl=presets.findLlmProviderPreset('glm-cn').baseUrl
  const service=new LlmQuota()
  const result=await service.query(draft,transport)
  const previous=[{label:'cash',value:'1 CNY',reset:0},{label:'week',value:'25%',reset:0}]
  const mixed=service.combine('glm-cn',result,previous,123)
  assert.deepEqual(mixed.filter(x=>x.cachedAt),[{...previous[0],cachedAt:123}])
  assert.deepEqual(service.combine('glm-cn',result,mixed,456),mixed)
  assert.deepEqual(result.map(quotaUsedPercent),[42,100])
  assert.deepEqual(['100%','80%','99.99%','0%','0 CNY'].map(value=>quotaUsedPercent({value})),
    [0,20,0.01,100,undefined])
  assert.deepEqual(result.map(x=>[x.label,x.value,x.reset]),[['5h','58%',0],['week','0%',1800000000000]])
  assert.ok(requests.every(r=>r.body==='' && new URL(r.url).hostname==='open.bigmodel.cn'))
  const parse=(name,obj)=>parseQuota(name,JSON.stringify(obj)).map(x=>x.value)
  assert.deepEqual(parse('deepseek',{balance_infos:[{currency:'CNY',total_balance:'0.00'}]}),['0 CNY'])
  assert.deepEqual(parse('siliconflow',{data:{totalBalance:'12.50',balance:'1',id:'private'}}),['12.5 CNY'])
  assert.deepEqual(parse('kimi',{data:{available_balance:-1}}),['-1 CNY'])
  assert.deepEqual(parse('glm-cn',{balanceInfo:{balance:0,giftBalance:1}}),['0 CNY','1 CNY'])
  assert.deepEqual(parse('opencode-go',{usage:{rolling:{percent:30},weekly:{percent:100},monthly:{percent:50}}}),['70%','0%','50%'])
  assert.deepEqual(parse('command-code',{windowLimits:{weekly:{used:2,cap:8}}}),['75%'])
  assert.deepEqual(parse('openrouter',{data:{total_credits:5,total_usage:1.23}}),['3.77 USD'])
  assert.deepEqual(parse('zai',{data:{limits:[{type:'TOKENS_LIMIT',percentage:null}]}}),[])
  assert.deepEqual(parse('opencode-go',{usage:{rolling:{percent:101}}}),['0%'])
  for (const [codes,expected] of [[[500,403],'denied'],[[403,429],'rate'],[[429,401],'auth']]) {
    let i=0
    const bothFail={async send(){return {statusCode:codes[i++],body:''}}}
    await assert.rejects(new LlmQuota().query(draft,bothFail),{message:expected})
  }
})

test('quota snapshots survive a cold read and cannot follow a new key, preset or connection', async () => {
  const disk = new Map()
  const store = {getSync:(id,d)=>disk.get(id)??d, putSync:(id,x)=>disk.set(id,x),
    deleteSync:id=>disk.delete(id),flush:async()=>{}}
  const load = () => moduleFrom('readerTranslation/services/LlmQuotaCache.ets', {
    '@kit.ArkData':{preferences:{getPreferencesSync:()=>store}},
    '@kit.ArkTS':{util:{TextEncoder:class { encodeInto(s){return Buffer.from(s)} }}},
    '../../Sha256':{sha256Hex:bytes=>crypto.createHash('sha256').update(bytes).digest('hex')},
  }).LlmQuotaCache
  const cache=load()
  const source={profile:{providerPresetId:'glm-cn',sourceProfileId:'1',baseUrl:'https://open.bigmodel.cn/api/paas/v4'},apiKey:'local-only'}
  const identity=cache.identity(source)
  const snap={identity,at:Date.now(),lines:[{label:'week',value:'0%',reset:0}]}
  await cache.write({},'1',snap)
  assert.ok(!disk.get('1').includes(source.apiKey))
  const fresh=load()
  assert.deepEqual(fresh.read({},'1',identity),snap)
  for(const edit of [{sourceProfileId:'2'},{providerPresetId:'zai'},{baseUrl:'https://example.org'}]) {
    assert.equal(fresh.read({},'1',fresh.identity({...source,profile:{...source.profile,...edit}})),undefined)
  }
  assert.equal(fresh.read({},'1',fresh.identity({...source,apiKey:'changed'})),undefined)
  source.profile.displayName='renamed'
  assert.deepEqual(fresh.read({},'1',fresh.identity(source)),snap)
  const gate = deferred()
  let sent = 0, cancelled = 0
  const query = { query: () => { sent++; return gate.promise }, cancel: () => { cancelled++ }, combine: (_,raw) => raw }
  const saved = fresh.refresh({},source,query,false)
  fresh.saveConnection({},source,identity)
  fresh.discardDraft(identity)
  const reopened = fresh.refresh({},source,query,true)
  assert.equal(sent,1)
  assert.equal(cancelled,0)
  gate.resolve([{label:'week',value:'80%',reset:0}])
  assert.equal(await saved,await reopened)
  assert.equal(load().read({},'1',identity).lines[0].value,'80%')
  const late=deferred()
  const abandoned=fresh.refresh({},source,{...query,query:()=>late.promise},true)
  await fresh.write({},'1')
  assert.equal(cancelled,1)
  late.resolve(snap.lines)
  await assert.rejects(abandoned,/cancelled/)
  assert.equal(load().read({},'1',identity),undefined)
})

// An explicit user correction supersedes the modal expectation: only the tested icon is busy.
test('model checks are independent, nonmodal, cancellable and ignore a late completion', async () => {
  const methods = connectionEditorMethods(['isPreset', 'stopProbe', 'checkConnection', 'recordCheck', 'checkText', 'edit', 'resetCatalog'])
  const code = ts.transpileModule(`class Editor { ${methods} }; return Editor`, {
    compilerOptions: { target: ts.ScriptTarget.ES2020 },
  }).outputText
  let opens = 0, cancels = 0
  const pending = [], messages = []
  class Check {
    run(_source, model) {
      if (model === 'error') throw Error('offline')
      const job = deferred()
      pending.push(job)
      return job.promise
    }
    cancel() { cancels++ }
  }
  const Editor = new Function('t', 'LlmConnectionCheck', 'LlmCheckHistory', 'openKomaBlockingLoading', code)(
    key => key, Check, historyStore().api, async () => { opens++; return () => {} })
  const editor = Object.assign(new Editor(), { getUIContext: () => ({}), busy: false, editorCurrent: () => true,
    probes: new Map(), checking: [],
    receipts: [], titleAction: { page: 'connection' },
    editing: { profile: { baseUrl: 'https://local.example', providerPresetId: '', modelDisabled: id => id === 'blocked' }, copy() { return {...this,profile:{...this.profile}} } },
    isCodexSource: () => false, showToast: message => messages.push(message) })
  editor.editing.apiKey = ''
  assert.equal(editor.checkText('public'), 'llm_check_catalog')
  editor.editing.apiKey = 'unverified'
  assert.equal(editor.checkText('public'), 'llm_check_public')
  await editor.checkConnection('blocked')
  const first = editor.checkConnection('a')
  await editor.checkConnection('a')
  assert.equal(editor.busy, false)
  assert.equal(opens, 0)
  assert.equal(pending.length, 1)
  const second = editor.checkConnection('b')
  assert.deepEqual(editor.checking, ['a','b'])
  editor.stopProbe('a')
  assert.equal(cancels, 1)
  assert.deepEqual(editor.checking, ['b'])
  pending[0].resolve('model')
  await first
  assert.equal(messages.length, 0)
  pending[1].resolve('model')
  await second
  assert.match(messages[0], /^b .*llm_check_model/)
  await editor.checkConnection('error')
  assert.match(messages[1], /llm_check_network/)
  assert.equal(opens, 0)
  assert.deepEqual(editor.checking, [])
  assert.deepEqual(editor.receipts.map(x => [x.model, x.result]), [['error','network'], ['b','model']])

  // A check for the preceding key can finish while another check owns the same icon.
  editor.resetQuota = () => {}
  const old = editor.checkConnection()
  editor.edit('key','changed')
  assert.equal(cancels,2)
  assert.deepEqual(editor.receipts,[])
  const current = editor.checkConnection()
  pending[2].resolve('verified')
  await old
  assert.deepEqual(editor.checking,[''])
  assert.deepEqual(editor.receipts,[])
  assert.equal(messages.length,2)
  pending[3].resolve('auth')
  await current
  assert.equal(editor.receipts[0].result,'auth')
  editor.edit('key','')
  const prompts=[]
  editor.toast = key => prompts.push(key)
  const presets = moduleFrom('readerTranslation/model/LlmProviderPresets.ets', {
    '../network/OpenAiEndpoint': moduleFrom('readerTranslation/network/OpenAiEndpoint.ets',{})
  }).LLM_PROVIDER_PRESETS
  for (const preset of presets) {
    Object.assign(editor.editing.profile,{providerPresetId:preset.id,baseUrl:preset.baseUrl})
    await editor.checkConnection()
  }
  assert.deepEqual(prompts,presets.map(()=>'llm_check_missing'))
  assert.equal(pending.length,4)
  assert.deepEqual(editor.receipts,[])
})


function historyStore(disk = new Map()) {
  const store = { getSync: (id,d) => disk.get(id) ?? d, putSync: (id,x) => disk.set(id,x),
    deleteSync: id => disk.delete(id), flush: async () => {} }
  const ark = { preferences: { getPreferencesSync: () => store } }
  const cache = moduleFrom('readerTranslation/services/LlmQuotaCache.ets', {
    '@kit.ArkData': ark, '@kit.ArkTS': { util: { TextEncoder: class { encodeInto(s){return Buffer.from(s)} } } },
    '../../Sha256': { sha256Hex: bytes => crypto.createHash('sha256').update(bytes).digest('hex') },
  })
  const api = moduleFrom('readerTranslation/services/LlmCheckHistory.ets', {
    '@kit.ArkData': ark, './LlmQuotaCache': cache,
  }).LlmCheckHistory
  return { api, disk }
}

test('local test results survive a restart, stay with the tested endpoint and never store credentials', () => {
  const { api, disk } = historyStore()
  const source = { profile: { sourceProfileId: 'a', providerPresetId: '', baseUrl: 'https://private.test',
    capabilities: { responses: true } }, apiKey: 'do-not-persist' }
  const connection = { result:'verified', model:'', at:1, elapsed:2 }
  const trial = { ...connection, result:'model', model:'m1' }
  const failure = { ...trial, result:'network', at:3 }
  const results = api.record(api.record([connection], trial), failure)
  api.save({}, source, results)
  assert.doesNotMatch(disk.get('a'), /private.test|do-not-persist/)
  const next = historyStore(disk).api
  const old=JSON.stringify({identity:api.identity(source),results})
  assert.deepEqual(historyStore(new Map([['a',old]])).api.read({},source),[failure])
  source.profile.displayName = 'new name'
  assert.deepEqual(next.read({},source), [failure,connection])
  for (const changes of [{sourceProfileId:'b'},{baseUrl:'https://other.test'},{capabilities:{responses:false}}]) {
    assert.deepEqual(next.read({}, {...source, profile:{ ...source.profile, ...changes }}), [])
  }
  assert.deepEqual(next.read({}, {...source, apiKey:'new-key'}), [])
  next.clear({}, 'a')
  assert.deepEqual(next.read({},source), [])

  const { LlmSourceProfile } = moduleFrom('readerTranslation/model/LlmSourceProfile.ets', { '@kit.ArkTS': {} })
  const glm = { apiKey: 'never-store', profile: Object.assign(new LlmSourceProfile(), {
    sourceProfileId: 'glm', providerPresetId: 'glm-cn', baseUrl: 'https://open.bigmodel.cn/api/paas/v4' }) }
  glm.profile.capabilities.chatCompletions = true
  const chat = { ...trial, model: 'glm-4-flash' }, moved = { ...trial, model: 'glm-5.4' }
  const all = [connection, chat, moved]
  api.save({}, glm, all)
  glm.profile.glmGeneral = true
  const reopened = historyStore(disk).api
  assert.deepEqual(reopened.read({}, glm), [connection, chat])
  reopened.save({}, glm, all)
  assert.doesNotMatch(disk.get('glm'), /never-store|bigmodel|https:/)
  assert.deepEqual(historyStore(disk).api.read({}, glm), all)
  glm.profile.glmGeneral = false
  assert.deepEqual(api.read({}, glm), [connection, chat])
})

function loadClock(is24HourClock, DateTimeFormat) {
  return moduleFrom('i18n/AppDateTime.ets', {
    './AppStrings': { AppStrings: { effectiveLocale: () => 'zh-Hans' } },
    '@kit.LocalizationKit': { i18n: { System: { is24HourClock } } },
  }, { Intl: { DateTimeFormat } })
}

test('midnight follows the device clock while preserving locale, date and day period', () => {
  let use24 = true
  const { appDateTime, appTime, appShortDateTime } = loadClock(() => use24, function (locale, options) {
    assert.equal(Object.hasOwn(options, 'hour12'), !use24)
    assert.equal(Object.hasOwn(options, 'hourCycle'), use24)
    if (use24) assert.equal(options.hourCycle, 'h23')
    else assert.equal(options.hour12, true)
    return new Intl.DateTimeFormat(locale, options)
  })
  for (const locale of ['zh-Hans', 'zh-Hant', 'en-US', 'ja-JP', 'ko-KR', '']) {
    for (const [day, minute, second, clock] of [[30, 34, 45, '00:34:45'], [24, 0, 5, '00:00:05']]) {
      const date = new Date(2026, 11, day, 0, minute, second)
      const at = date.getTime()
      const numeric = { year: 'numeric', month: 'numeric', day: 'numeric' }
      const time = { hour: '2-digit', minute: '2-digit' }
      const formats = [
        [() => appDateTime(at, true, locale), { ...numeric, ...time, second: '2-digit' }],
        [() => appTime(at, locale), time],
        [() => appShortDateTime(at, locale), { ...numeric, month: 'short', hour: 'numeric', minute: '2-digit' }],
      ]
      for (const clock24 of [true, false]) {
        use24 = clock24
        for (const [render, fields] of formats) {
          const expected = new Intl.DateTimeFormat(locale || undefined, {
            ...fields, ...(use24 ? { hourCycle: 'h23' } : { hour12: true }),
          })
          const text = render()
          const parts = expected.formatToParts(date)
          assert.equal(text, use24 ? parts.map(p => p.value).join('') : expected.format(date))
          if (fields.day && day === 24) assert.ok(text.includes('24'))
          if (use24) {
            assert.doesNotMatch(text, /24:/)
            if (fields.hour === '2-digit') assert.ok(text.includes(fields.second ? clock : clock.slice(0, 5)))
          } else {
            const period = parts.find(p => p.type === 'dayPeriod')
            assert.ok(period && text.includes(period.value))
            // Japanese h11 naturally starts at 0, including 午前00 for a two-digit hour.
            const hour = parts.find(p => p.type === 'hour').value
            if (expected.resolvedOptions().hourCycle === 'h11') assert.match(hour, /^0{1,2}$/)
            else assert.equal(hour, '12')
          }
        }
      }
    }
  }
})

test('legacy ICU corrects only the hour part and falls back when parts are unavailable', () => {
  const at = new Date(2026, 11, 24, 0, 0, 5).getTime()
  let withParts = true
  const clock = loadClock(() => true, function () {
    const format = date => {
      assert.equal(date.getTime(), at)
      return '24日 24:00'
    }
    if (!withParts) return { format }
    return { format, formatToParts(date) {
      assert.equal(date.getTime(), at)
      return [{ type: 'day', value: '24' }, { type: 'literal', value: '日 ' },
        { type: 'hour', value: '24' }, { type: 'literal', value: ':00' }]
    } }
  })
  for (const render of [clock.appDateTime, clock.appTime, clock.appShortDateTime]) {
    withParts = true
    assert.equal(render(at), '24日 00:00')
    withParts = false
    assert.equal(render(at), '24日 24:00')
  }
})

test('reader clock, comments and sync do not override shared clock formatting', () => {
  for (const file of ['readerLab/ReaderCornerIndicators.ets', 'components/SourceCommentsSheet.ets', 'pages/DeviceSyncPages.ets']) {
    const source = fs.readFileSync(path.join(base, file), 'utf8')
    assert.doesNotMatch(source, /\bhour12\s*:|\.toLocaleString\s*\(\s*\)/, file)
  }
})

test('quota countdown is relative and local timestamps obey clock preference independently of language', () => {
  const strings = JSON.parse(fs.readFileSync(path.resolve(base, '../resources/zh_CN/element/string.json'))).string
  const get = key => strings.find(s => s.name === key).value
  const app = { AppStrings: { get, format: (key, x) => get(key).replace('%s',x), effectiveLocale: () => 'zh-Hans' } }
  let use24 = true
  const dateTimeMod = moduleFrom('i18n/AppDateTime.ets', { './AppStrings': app,
    '@kit.LocalizationKit': { i18n: { System: { is24HourClock: () => use24 } } } })
  const { appDateTime, appTime } = dateTimeMod
  const { quotaResetText, normalizeQuotaErrorCode, quotaErrorFullKey, quotaCachedErrorPrefix, quotaTimestampText } =
    moduleFrom('components/ModelProviderTime.ets', { '../i18n/AppDateTime': dateTimeMod, '../i18n/AppStrings': app })
  for (const [minutes,expected] of [[4500,'3 天 3 小时后重置'],[180,'3 小时后重置'],[85,'1 小时 25 分钟后重置'],
    [1,'1 分钟后重置'],[0.2,'1 分钟内重置'],[0,'已到重置时间，待更新']]) {
    assert.equal(quotaResetText(5000+minutes*60000, 5000), expected)
  }
  const t = new Date(2026,11,25,15,4,5).getTime()
  const sameDay = new Date(2026,11,25,23,59,0).getTime()
  const nextDay = new Date(2026,11,26,0,0,5).getTime()
  assert.match(appDateTime(t,true),/15:04:05/)
  assert.doesNotMatch(appDateTime(t),/上午|下午/)
  assert.match(appDateTime(t,false,'en-US'),/15:04/)
  assert.equal(quotaTimestampText(t, sameDay), appTime(t))
  assert.doesNotMatch(quotaTimestampText(t, sameDay), /2026/)
  assert.equal(quotaTimestampText(t, nextDay), appDateTime(t))
  assert.match(quotaTimestampText(t, nextDay), /2026/)
  use24 = false
  assert.match(appDateTime(t),/下午/)
  assert.match(appDateTime(t,false,'en-US'),/PM/)
  assert.match(quotaTimestampText(t, sameDay),/下午/)
  assert.match(quotaTimestampText(t, sameDay,'en-US'),/PM/)
  for (const [code,shortLabel,fullKey] of [['auth','认证失败','llm_check_auth'],['rate','请求限流','llm_check_rate'],
    ['denied','无权限','llm_check_denied'],['unavailable','刷新失败','llm_quota_unavailable'],
    ['rejected','刷新失败','llm_quota_unavailable']]) {
    const normalized = normalizeQuotaErrorCode(code)
    assert.equal(quotaErrorFullKey(normalized), fullKey)
    assert.equal(quotaCachedErrorPrefix(normalized), `${shortLabel} · 上次更新`)
  }
  assert.equal(normalizeQuotaErrorCode(''), '')
  for (const dir of ['base','en_US','zh_CN','zh_Hant','ja_JP','ko_KR']) {
    const list = JSON.parse(fs.readFileSync(path.resolve(base, `../resources/${dir}/element/string.json`))).string
    const byName = new Map(list.map(item => [item.name, item.value]))
    for (const key of ['llm_quota_cached_error_prefix',
      'llm_quota_error_unavailable','llm_quota_error_auth','llm_quota_error_rate','llm_quota_error_denied']) {
      assert.ok(typeof byName.get(key) === 'string' && byName.get(key).length > 0, `${dir}:${key}`)
    }
    assert.ok(byName.get('llm_quota_cached_error_prefix').includes('%s'), `${dir}:placeholder`)
  }
})

test('explicit custom keyless connections omit Authorization across readiness and both translation factories without weakening presets or OAuth', async () => {
  const endpoints = moduleFrom('readerTranslation/network/OpenAiEndpoint.ets', {})
  const profile = moduleFrom('readerTranslation/model/LlmSourceProfile.ets', { '@kit.ArkTS': {} })
  const presets = moduleFrom('readerTranslation/model/LlmProviderPresets.ets', { '../network/OpenAiEndpoint': endpoints })
  const contract = moduleFrom('readerTranslation/services/LlmSourceProfileContract.ets', {
    '../model/LlmSourceProfile': profile, '../model/LlmProviderPresets': presets,
  })
  const codec = moduleFrom('readerTranslation/services/LlmSourceProfileCodec.ets', {
    '../model/LlmSourceProfile': profile, '../model/LlmProviderPresets': presets, './LlmSourceProfileContract': contract,
  })
  const oauth = moduleFrom('readerTranslation/model/CodexOAuth.ets', {})
  const tokenCodec = moduleFrom('readerTranslation/services/CodexOAuthTokenCodec.ets', { '../model/CodexOAuth': oauth })
  const sourceMod = moduleFrom('readerTranslation/KomaTranslationLlmSource.ets', {
    './model/LlmSourceProfile': profile, './services/LlmSourceProfileCodec': codec,
    './services/CodexOAuthTokenCodec': tokenCodec,
  })
  const settingsMod = moduleFrom('readerTranslation/KomaTranslationSettings.ets', {
    './settings/KoharuServerEndpoint': moduleFrom('readerTranslation/settings/KoharuServerEndpoint.ets', {}),
    './KomaTranslationLlmSource': sourceMod, './model/LlmSourceProfile': profile,
    './services/CodexOAuthTokenCodec': tokenCodec, './services/LlmSourceProfileContract': contract,
    '@kit.AssetStoreKit': { asset: {} }, '@kit.CryptoArchitectureKit': { cryptoFramework: {} },
    '@kit.ArkUI': { AppStorageV2: { connect: () => ({ revision: 0 }) } }, '@kit.ArkTS': { buffer: {} },
  }, { ObservedV2: value => value, Trace: () => {} })
  const make = (id, opts = {}) => {
    const s = new settingsMod.KomaTranslationSettingsSnapshot()
    const src = new sourceMod.KomaTranslationLlmSource()
    Object.assign(src.profile, { sourceProfileId: id, displayName: id, sourceRevision: 1,
      sourceType: opts.type || profile.LLM_SOURCE_TYPE_OPENAI_COMPATIBLE,
      providerPresetId: opts.preset || '', baseUrl: opts.url ?? 'http://192.0.2.10:8090/v1',
      disabledModelIds: opts.disabled || [] })
    Object.assign(src.profile.capabilities, { chatCompletions: opts.chat !== false, responses: !!opts.responses, imageInput: true })
    src.apiKey = opts.key ?? ''
    Object.assign(s, { route: 'local', sourceProfileId: id, apiModel: 'qwen4-35b-a3b-vllm', multimodal: true, llmSources: [src] })
    return s
  }
  const custom = make('custom', { key: '   ' })
  assert.equal(custom.textConfigured(), true)
  assert.equal(make('disabled', { disabled: ['qwen4-35b-a3b-vllm'] }).textConfigured(), false)
  assert.equal(make('preset', { preset: 'command-code', url: endpoints.COMMAND_CODE_BASE_URL, key: '   ' }).textConfigured(), false)
  assert.equal(make('codex', { type: profile.LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL, url: '', chat: false, responses: true }).textConfigured(), false)

  const sent = []
  const fakeHttp = { async requestText(url, _m, headers) {
    sent.push({ url, headers })
    return { statusCode: 200, body: '{"choices":[{"message":{"content":"{}"},"finish_reason":"stop"}]}' }
  } }
  const active = { current: custom }
  const settingsStub = { KomaTranslationSettings: { load: async () => active.current, assertRevision() {} } }
  const analyzerMod = moduleFrom('readerTranslation/services/ComicResponsesPageAnalyzer.ets', {
    '../model/LlmModelRoutes': testModelRoutes, '../model/CodexOAuth': oauth, '../model/LlmSourceProfile': profile,
    './ExperimentalCodexOAuthService': {}, '../KomaTranslationSettings': settingsStub,
    '@kit.AbilityKit': {}, '@kit.ArkTS': { util: { generateRandomUUID: () => 'session' } },
    '../constants/TranslationHttpIdentity': { TranslationHttpIdentity: { USER_AGENT: 'test' } },
    '../../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn() {}, info() {} } },
    '../network/AxiosHttpClient': { AxiosHttpClient: fakeHttp }, '../network/OpenAiEndpoint': endpoints,
    './ComicPageAnalysisParser': { ComicPageAnalysisParser: { validateRequest() {}, validateAnalyzerIdentity() {}, parse: () => ({}) } },
    './ComicPageAnalyzer': { ComicPageAnalyzerCapabilities: class {} },
    './ComicResponsesProtocol': { ComicResponsesProtocol: { buildPrompt: () => 'p', extractChatJson: () => '{}', extractAssistantJson: () => '{}' } },
    './ComicResponsesImagePayload': { ComicResponsesImagePayload: { dataUrl: () => 'data:image/png;base64,AA==' } },
  })
  const textMod = moduleFrom('readerTranslation/services/ComicResponsesTextTranslator.ets', {
    '../model/LlmModelRoutes': testModelRoutes, '../model/CodexOAuth': oauth, '../model/LlmSourceProfile': profile,
    './ExperimentalCodexOAuthService': {}, '../KomaTranslationSettings': settingsStub,
    '@kit.AbilityKit': {}, '../../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn() {}, info() {} } },
    './ComicVisualTranslationBackend': {}, './ComicResponsesPageAnalyzer': analyzerMod,
    './ComicResponsesImagePayload': { ComicResponsesImagePayload: { dataUrl: () => 'data:image/png;base64,AA==' } },
    './ComicResponsesRegionImagePayload': { ComicResponsesRegionImagePayload: { build: async () => [] } },
    './ComicResponsesTextTranslationProtocol': {
      COMIC_TEXT_TRANSLATION_INPUT_MULTIMODAL: 'multimodal', COMIC_TEXT_TRANSLATION_INPUT_TEXT_ONLY: 'text_only',
      ComicResponsesTextTranslationProtocol: { validateInputMode() {}, buildPrompt: () => 'p', parse: () => ({ diagnostics: {} }) },
    },
  })
  const core = new analyzerMod.ComicResponsesProviderCore(fakeHttp)
  await assert.rejects(core.requestJson('hi', '', Object.assign(new analyzerMod.ComicResponsesCallConfig(),
    { baseUrl: 'http://192.0.2.10:8090/v1', model: 'm', chat: true, accessToken: '   ' })), /credential is missing/)
  await assert.rejects(core.requestJson('hi', '', Object.assign(new analyzerMod.ComicResponsesCallConfig(),
    { baseUrl: 'https://chatgpt.com/backend-api/codex', model: 'm', codexCompatibility: true, allowAnonymous: true, accessToken: '' })), /credential is missing/)
  assert.equal(sent.length, 0)

  const analyzer = await analyzerMod.ComicPageAnalyzerFactory.create({})
  await analyzer.analyze({ imageFilePath: '/p', imageHash: 'h', imagePreparationProfile: { mimeType: 'image/png' } })
  const translator = await textMod.ComicTextTranslatorFactory.create({}, 'text_only', -1, fakeHttp)
  await translator.translate({ source: { pageIndex: 0, imageWidth: 1, imageHeight: 1 }, document: { blocks: [] } })
  assert.equal(sent.length, 2)
  assert.ok(sent.every(r => !Object.prototype.hasOwnProperty.call(r.headers, 'Authorization')))

  active.current = make('glm', { preset: 'glm-cn', url: endpoints.GLM_CHAT_BASE_URL, key: 'offline-test' })
  active.current.apiModel = 'glm-5.4'
  active.current.textSource().profile.glmGeneral = true
  const glmAnalyzer = await analyzerMod.ComicPageAnalyzerFactory.create({})
  await glmAnalyzer.analyze({ imageFilePath: '/p', imageHash: 'h', imagePreparationProfile: { mimeType: 'image/png' } })
  const glmText = await textMod.ComicTextTranslatorFactory.create({}, 'text_only', -1, fakeHttp)
  await glmText.translate({ source: { pageIndex: 0, imageWidth: 1, imageHeight: 1 }, document: { blocks: [] } })
  assert.deepEqual(sent.slice(2).map(r => r.url), Array(2).fill('https://open.bigmodel.cn/api/v1/responses'))
  active.current.multimodal = false
  await assert.rejects(analyzerMod.ComicPageAnalyzerFactory.create({}), /image input/)
  assert.equal(sent.length, 4)

  active.current = make('preset', { preset: 'command-code', url: endpoints.COMMAND_CODE_BASE_URL, key: '   ' })
  await assert.rejects(analyzerMod.ComicPageAnalyzerFactory.create({}), /not configured/)
  await assert.rejects(textMod.ComicTextTranslatorFactory.create({}, 'text_only', -1, fakeHttp), /not configured/)
})
