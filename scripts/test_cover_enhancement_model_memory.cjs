// Executes real CoverEnhancementPreferences logic with ArkData-like preferences storage.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

const root = path.resolve(__dirname, '../entry/src/main/ets')
const stored = new Map()
const persisted = new Map()
let failNextFlush = false
let delayNextFlush = null

function storeFor(name) {
  if (!stored.has(name)) stored.set(name, new Map())
  if (!persisted.has(name)) persisted.set(name, new Map())
  const memory = stored.get(name)
  const disk = persisted.get(name)
  return {
    async get(key, fallback) { return memory.has(key) ? memory.get(key) : fallback },
    async has(key) { return memory.has(key) },
    async put(key, value) { memory.set(key, value) },
    async delete(key) { memory.delete(key) },
    async flush() {
      const delay = delayNextFlush
      delayNextFlush = null
      if (delay) await delay.promise
      if (failNextFlush) {
        failNextFlush = false
        throw new Error('injected_flush_failure')
      }
      disk.clear()
      for (const [key, value] of memory) disk.set(key, value)
    },
  }
}

const preferencesMock = { getPreferences: async (_ctx, name) => storeFor(name) }
const activity = { BackupRestoreActivity: { runWrite: write => write() } }

// freshModule=true simulates a new app process (empty session cache and queue);
// freshModule=false reuses the process singleton like reopening a sheet.
function loadPrefs(freshModule) {
  if (!freshModule && cached) return cached
  const source = fs.readFileSync(path.join(root, 'model/CoverEnhancementPreferences.ets'), 'utf8')
  const js = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const exports = {}
  vm.runInNewContext(js, {
    exports, Promise, Error, Map,
    require(name) {
      if (name === '@kit.ArkData') return { preferences: preferencesMock }
      if (name === './BackupRestoreActivity') return activity
      return {}
    },
  })
  if (!freshModule) cached = exports
  return exports
}
let cached

async function main() {
  const prefs = loadPrefs(false)
  const ctx = {}
  const available = ['model_a', 'model_b', 'default_model']

  assert.equal(prefs.resolveInitialCoverModel(available, 'model_b', 'model_a', 'default_model'), 'model_b')
  assert.equal(prefs.resolveInitialCoverModel(available, 'removed_model', 'model_a', 'default_model'), 'model_a')
  assert.equal(prefs.resolveInitialCoverModel(available, '', 'model_a', 'default_model'), 'model_a')
  assert.equal(prefs.resolveInitialCoverModel(available, '', undefined, 'default_model'), 'default_model')
  assert.equal(prefs.resolveInitialCoverModel(available, 'removed_model', undefined, 'default_model'), 'default_model')

  assert.equal(await prefs.loadLastCoverEnhancementModel(ctx), '')
  await prefs.rememberCoverEnhancementModel(ctx, 'model_b')
  assert.equal(await loadPrefs(true).loadLastCoverEnhancementModel(ctx), 'model_b', 'non-default choice persists across restart')

  // Immediate sheet reopen in the same process while the disk write is still flushing sees the latest choice.
  let releaseFlush
  delayNextFlush = { promise: new Promise(resolve => { releaseFlush = resolve }) }
  const pendingSave = prefs.rememberCoverEnhancementModel(ctx, 'model_a')
  const immediateRead = loadPrefs(false).loadLastCoverEnhancementModel(ctx)
  releaseFlush()
  await pendingSave
  assert.equal(await immediateRead, 'model_a')

  // Failed flush rolls back session state and restores the previously persisted value.
  failNextFlush = true
  await assert.rejects(prefs.rememberCoverEnhancementModel(ctx, 'model_b'), /injected_flush_failure/)
  assert.equal(await prefs.loadLastCoverEnhancementModel(ctx), 'model_a')
  assert.equal(await loadPrefs(true).loadLastCoverEnhancementModel(ctx), 'model_a')

  // A failure in an older queued write must not roll back a newer selection, even for the same model id.
  failNextFlush = true
  const failed = prefs.rememberCoverEnhancementModel(ctx, 'model_b')
  const newer = prefs.rememberCoverEnhancementModel(ctx, 'model_b')
  await assert.rejects(failed, /injected_flush_failure/)
  await newer
  assert.equal(await prefs.loadLastCoverEnhancementModel(ctx), 'model_b')
  assert.equal(await loadPrefs(true).loadLastCoverEnhancementModel(ctx), 'model_b')

  console.log('Cover enhancement remembers last selected model, persists it locally, and rolls back failed writes')
}

main().catch(error => { console.error(error); process.exitCode = 1 })
