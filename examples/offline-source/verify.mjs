// Exercise the standalone WASM with Koma's request envelope. No network or device needed.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { createHash } from 'node:crypto'
import { homedir } from 'node:os'

const matrix = process.argv.includes('--matrix')
const fixture = matrix ? (await import('../../scripts/source_settings_fixture.cjs')).fixture : undefined

async function check(rich, modern) {
  const filename = rich ? 'offline-capabilities-v2.koma' : 'offline-example.koma'
  const archive = fileURLToPath(new URL('./target/' + filename, import.meta.url))
  const extract = name => execFileSync('unzip', ['-p', archive, name])
  const manifest = JSON.parse(extract('manifest.json'))
  const bytes = extract('source.wasm')
  assert.equal(createHash('sha256').update(bytes).digest('hex'), manifest.wasmSha256)
  assert.deepEqual(extract(manifest.icon), readFileSync(new URL('./icon.png', import.meta.url)))
  if (rich) for (const data of [bytes, extract('manifest.json'), extract(manifest.icon)]) {
    assert.equal(data.includes(Buffer.from(homedir())), false)
  }
  const { instance } = await WebAssembly.instantiate(bytes)
  const wasm = instance.exports
  // Reserve one extra page for this small host's inputs, outside the module's data segment.
  const input = wasm.memory.grow(1) * 65536
  function write(value) {
    const bytes = Buffer.from(JSON.stringify(value))
    assert.ok(bytes.length <= 65536)
    new Uint8Array(wasm.memory.buffer, input, bytes.length).set(bytes)
    return bytes.length
  }
  assert.equal(wasm.koma_source_init(input, write(manifest)), 0)
  function call(operation, args = {}, hostFeatures = [], settings = {}) {
    const len = write({type: 'request', version: 1, requestId: operation,
      operation, sourceId: manifest.id, args, settings, hostFeatures})
    const ptr = operation === 'source_info' ? wasm.koma_source_info() :
      wasm['koma_source_' + operation](input, len)
    const view = new DataView(wasm.memory.buffer, ptr)
    assert.equal(view.getUint32(0, true), 0x4B4F4D41)
    const body = Buffer.from(wasm.memory.buffer, ptr + 16, view.getUint32(8, true))
    const response = JSON.parse(body.toString('utf8'))
    assert.equal(response.operation, operation)
    assert.equal(view.getUint32(4, true), Number(response.ok))
    wasm.koma_source_free(ptr)
    return response
  }
  assert.equal(call('source_info').data.sourceInfo.id, manifest.id)
  const listingId = call('get_listings').data.listings[0].id
  const mangaId = call('get_manga_list', {listingId}).data.items[0].id
  assert.equal(call('search', {query: '灯塔'}).data.items[0].id, mangaId)
  assert.deepEqual(call('search', {query: '无匹配'}).data.items, [])
  const work = call('get_manga', {mangaId}).data.manga
  const legacy = call('get_chapters', {mangaId}).data.items
  const chapters = call('get_chapters', {mangaId}, ['chapter_reading_order_v1']).data.items
  assert.deepEqual(legacy, chapters.map(({readingOrder, readingGroup, continuationEligible, ...base}) => base))
  assert.deepEqual(chapters.map(c => c.readingOrder), [0, 1])
  for (const chapter of chapters) {
    const args = {mangaId, chapterId: chapter.id}
    assert.equal(call('get_pages', args).error.code, 'host_feature_required')
    const pages = call('get_pages', args, ['text_page_image_v1']).data.pages
    assert.equal(pages.length, chapter.pageCount)
    assert.equal(pages[0].image.text.heading, chapter.title)
    assert.ok(pages[0].image.text.paragraphs[0].trim())
    if (!matrix) console.log(work.title, chapter.title, pages[0].image.text.paragraphs[0])
  }
  const info = call('source_info').data
  assert.equal(info.capabilities.home, false)
  assert.equal(info.capabilities.settings, rich)
  if (!matrix) return
  let calls = 0
  let observations = {}
  let host, features
  const f = fixture({
    './SourceHostFeatures': { sourceHostFeatures: () => features },
    './SourceSettingObservationStore': { appSourceSettingObservationStore: {
      configure() {}, loadForSource: async () => observations,
    } },
    './SourceRuntimeService': { runRegisteredSourceRequestByIdAsync: async (_registry, sourceId, json) => {
      calls++
      const req = JSON.parse(host.sourceRequestWithHostFeatures(json))
      assert.equal(sourceId, manifest.id)
      assert.equal(req.hostHints.network, false)
      assert.deepEqual(req.settings, {})
      return { response: call(req.operation, req.args, features, req.settings) }
    } },
  })
  try {
    host = f.load('SourceHostFeatures', () => ({ normalizeSourceEnvironment: () => undefined,
      SOURCE_IMAGE_PROCESSOR_FEATURE: 'source_required_image_decode_wasm_v1', deviceInfo: { sdkApiVersion: 23 } }))
    assert.ok(host.sourceHostFeatures().includes(f.rich.SETTINGS_V2))
    features = host.sourceHostFeatures().filter(name => modern || name !== f.rich.SETTINGS_V2)
    const metadata = f.load('SourcePackageMetadata', () => ({}))
    assert.ok(metadata.validHostFeatureDeclarations(manifest.requiredHostFeatures, manifest.optionalHostFeatures))
    assert.ok(f.rich.settingsExportPresent(bytes))
    const entry = { sourceId: manifest.id, capabilities: info.capabilities.settings ? ['settings'] : [],
      wasmBytes: bytes, optionalHostFeatures: manifest.optionalHostFeatures }
    const registry = { lookup: () => ({ entry }) }
    const store = f.exports.appSourceSettingsStore
    store.configure({ filesDir: '/app' })
    const get = async () => {
      const result = await f.exports.loadSourceSettingsDescriptorsAsync(registry, manifest.id)
      assert.equal(result.ready, true)
      return result.descriptors
    }
    const saved = () => store.loadForSource(manifest.id)
    const catalog = call('get_chapters', { mangaId }, features).data
    observations = catalog.settingObservations ?? {}
    const old = { opaque: ['keep'], caption: 'saved' }
    store.importAll({ [manifest.id]: old })
    const fields = await get()
    assert.deepEqual(saved(), old)
    if (!rich) {
      assert.equal(calls, 0)
      assert.deepEqual(fields, [])
    } else if (!modern) {
      assert.deepEqual(fields.map(row => row.kind), ['string', 'string', 'range'])
      assert.equal(fields.some(row => row.settingsVersion), false)
      store.saveForSource(manifest.id, f.rich.sourceSettingsDraft(fields, saved()), fields)
      assert.equal(saved().caption, old.caption)
      assert.deepEqual(saved().opaque, old.opaque)
    } else {
      assert.deepEqual(fields.map(field => field.id), JSON.parse(readFileSync(
        new URL('./settings-v2.json', import.meta.url))).settings.map(item => item.id))
      const groups = fields.find(field => field.id === 'groups')
      assert.deepEqual(groups.suggestions, ['Harbor', 'Coast', 'North'])
      const edit = (schema, changes) => {
        const initial = f.rich.sourceSettingsDraft(schema, saved())
        store.saveForSource(manifest.id, { ...initial, ...changes }, schema, initial, store.revisionForSource(manifest.id))
      }
      edit(fields, { legacy: true })
      assert.deepEqual(saved(), { ...old, legacy: true })
      const legacyForm = await get()
      assert.equal(legacyForm.find(field => field.id === 'words').kind, 'string')
      edit(legacyForm, { legacy: false, words: '海风,,船', scale: 9, demoAccount: true })
      const restored = await get()
      assert.equal(f.rich.validRichValue(restored.find(field => field.id === 'words'), saved().words), false)
      assert.equal(f.rich.validRichValue(restored.find(field => field.id === 'scale'), saved().scale), false)
      const account = call('get_authentication', {}, features, saved()).data
      assert.equal(account.authenticated, true)
      assert.equal(f.rich.settingCondition(restored.find(field => field.id === 'member').enabledWhen, {}, true), true)
      edit(restored, { caption: 'updated', order: ['p1:+island', 'p1:-coast', 'p1:+harbor'] })
      assert.equal(saved().words, '海风,,船')
      assert.equal(saved().scale, 9)
      assert.equal(saved().groups, undefined)
      assert.deepEqual(saved().opaque, old.opaque)
      const page = call('get_pages', { mangaId, chapterId: chapters[0].id }, features, saved()).data.pages[0]
      assert.ok(page.image.text.paragraphs[0].endsWith('updated'))
      const prior = calls
      const broken = Buffer.from(bytes)
      const symbol = broken.indexOf('koma_source_get_settings')
      assert.ok(symbol > 0)
      broken[symbol] = 120
      const missing = await WebAssembly.instantiate(broken)
      assert.equal(missing.instance.exports.koma_source_get_settings, undefined)
      entry.wasmBytes = broken
      assert.deepEqual(await get(), [])
      assert.equal(calls, prior)
    }
    console.log(modern ? 'v2 host' : 'legacy features', filename, manifest.version, 'PASS')
  } finally { f.rdb.close() }
}

if (matrix) {
  execFileSync(process.execPath, ['--test', '--test-name-pattern=offline archive registration',
    fileURLToPath(new URL('../../scripts/test_source_install_worker.cjs', import.meta.url))], {
    env: { ...process.env, KOMA_OFFLINE_MATRIX: '1' }, stdio: 'inherit',
  })
}
for (const modern of matrix ? [false, true] : [false]) {
  for (const rich of matrix ? [false, true] : [false]) await check(rich, modern)
}
