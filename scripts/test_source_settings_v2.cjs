const test = require('node:test')
const assert = require('node:assert/strict')
const { scan } = require('./check_source_specialization.cjs')
const { fixture } = require('./source_settings_fixture.cjs')
const wire = require('../examples/offline-source/settings-v2.json')

test('reject invalid documents as a whole and ignore optional additions', t => {
  const f = fixture()
  t.after(() => f.rdb.close())
  const decode = settings => f.rich.decodeRichSettings({ settingsVersion: 2, settings })
  const field = { id: 'a', kind: 'boolean', label: 'A', default: true }
  const group = { id: 'g', kind: 'section', label: 'G', children: ['a'] }
  assert.equal(decode([group, { ...field, future: false }]).length, 2)
  for (const id of ['accessKey', 'PRIVATE_key', 'signature', 'auth', 'passcode', 'Bearer', 'authKey']) {
    assert.throws(() => decode([{ ...field, id, kind: 'string', default: 'opaque' }]), /source_settings_invalid_schema/)
  }
  assert.equal(decode([{ ...field, id: 'author' }])[0].id, 'author')
  const other = { ...field, id: 'b' }
  for (const invalid of [
    [group], [field, field], [group, field, { ...group, id: 'h' }],
    [{ ...group, children: ['a', 'a'] }, field],
    [{ ...group, children: ['h'] }, { ...group, id: 'h', kind: 'subpage', children: ['g'] }],
    [{ ...field, enabledWhen: { settingId: 'b', equals: true } }, { ...other, recomputeOnChange: ['a'] }],
    [{ ...field, visibleWhen: { authenticated: true, equals: false } }],
    [{ ...field, visibleWhen: { settingId: 'b', contains: 'any' } }, other],
    [{ ...field, default: 0 }], [{ ...field, id: '__proto__' }], [{ ...field, kind: 'script' }],
    [{ ...field, kind: 'number', minValue: 0, maxValue: 2, step: 1, default: 1.5 }],
    [{ ...field, kind: 'string', validation: { kind: 'positive_integer', message: 'invalid' }, default: '-2' }],
    [{ ...field, kind: 'string', validation: { kind: 'uuid_list', message: 'invalid' }, default: 'bad' }],
    [{ ...field, kind: 'url', default: 'https://example.invalid', options: [{ id: 'http://example.invalid', label: 'X' }] }],
    Array.from({ length: 129 }, (_, i) => ({ ...field, id: 'item' + i })),
    [field, ...Array.from({ length: 6 }, (_, i) => ({ ...group, id: 'g' + i, children: [i ? 'g' + (i - 1) : 'a'] }))],
  ]) assert.throws(() => decode(invalid), /source_settings_invalid_schema/)
  assert.equal(f.rich.checkedSettingsManifest({ operations: ['settings'], future: true }), true)
  for (const bad of [null, [], { network: 1 }, { settings: false }, { operations: [] },
    { operations: ['settings', 'get_settings'] }, { operations: ['settings', 2] }]) {
    assert.equal(f.rich.checkedSettingsManifest(bad), false)
  }
  for (const [subject, predicate] of [['sourceId', " ===\n 'site'"], ['url', ".includes('/specific/')"],
    ['source.name', " === 'Site'"], ['manifest.version', " === '1.0'"], ['field.label', " === 'Option'"],
    ['hostname', ".endsWith('.invalid')"]]) {
    const input = subject + predicate
    assert.ok(scan('sourceRuntime/Route.ets', 'if (' + input + ') use()').length, input)
  }
  assert.deepEqual(scan('sourceRuntime/Route.ets', 'if (entry.sourceId === current.sourceId) use()'), [])
})

test('descriptor loading waits for native Java regex validation and fails closed', async t => {
  const field = { id: 'filter', kind: 'string', label: 'Filter', default: '[',
    validation: { kind: 'java_regex', message: 'invalid' } }
  const data = { settingsVersion: 2, settings: [field] }
  const checked = []
  let response = { responseOk: true, response: { ok: true, data } }
  const f = fixture({
    './SourceRuntimeService': { runRegisteredSourceRequestById: () => response,
      runRegisteredSourceRequestByIdAsync: async () => response },
    './NativeSourceRuntime': { NativeSourceRuntime: { javaRegex: async value => {
      checked.push(value)
      if (value === 'offline') throw Error('unavailable')
      return { ok: true, data: { valid: value === 'ok' } }
    } } },
  })
  t.after(() => f.rdb.close())
  const name = Buffer.from('koma_source_get_settings')
  const wasmBytes = Uint8Array.from([0, 97, 115, 109, 1, 0, 0, 0, 1, 4, 1, 96, 0, 0, 3, 2, 1, 0,
    7, name.length + 4, 1, name.length, ...name, 0, 0, 10, 4, 1, 2, 0, 11])
  assert.ok(WebAssembly.validate(wasmBytes))
  const entry = { capabilities: ['settings'], optionalHostFeatures: [f.rich.SETTINGS_V2], wasmBytes }
  const registry = { lookup: () => ({ entry }) }
  f.exports.appSourceSettingsStore.configure({ filesDir: '/app' })
  for (const value of ['[', 'offline', 'ok']) {
    field.default = value
    const result = await f.exports.loadSourceSettingsDescriptorsAsync(registry, 'A')
    assert.equal(result.ready, value === 'ok')
    assert.equal(result.descriptors.length, value === 'ok' ? 1 : 0)
  }
  assert.deepEqual(checked, ['[', 'offline', 'ok'])
  assert.deepEqual(f.exports.normalizeSourceSettingDescriptors({ ok: true, data: null }), [])
  const warnings = []
  t.mock.method(console, 'warn', text => warnings.push(text))
  const flat = { settings: [{ id: 'name', kind: 'string', label: 'Name', default: '' }] }
  for (const invalid of [null, [], 'bad', flat]) {
    response = { responseOk: invalid === flat, response: { ok: true, data: invalid } }
    assert.deepEqual(f.exports.fetchSourceSettingDescriptors(registry, 'A'), [])
    assert.equal((await f.exports.loadSourceSettingsDescriptorsAsync(registry, 'A')).ready, false)
  }
  assert.deepEqual(warnings, Array(8).fill('[Source] source_settings_invalid_schema'))
  entry.optionalHostFeatures = []
  assert.equal(f.exports.fetchSourceSettingDescriptors(registry, 'A')[0].id, 'name')
  assert.equal((await f.exports.loadSourceSettingsDescriptorsAsync(registry, 'A')).ready, true)
})

test('rejecting interior blank lines scales linearly for large keyword pastes', t => {
  const f = fixture()
  t.after(() => f.rdb.close())
  const field = { kind: 'token_list', itemValidator: 'text', storageFormat: 'array' }
  function elapsed(count) {
    const input = 'a' + '\n'.repeat(count) + 'b'
    const start = performance.now()
    assert.equal(f.rich.appendTokenInput(field, [], input), undefined)
    return performance.now() - start
  }
  // Allow scheduling noise and twice the linear growth for a fourfold increase.
  const small = Math.min(elapsed(5000), elapsed(5000))
  const large = Math.min(elapsed(20000), elapsed(20000))
  assert.ok(large < Math.max(40, small * 8), `5k: ${small}ms, 20k: ${large}ms`)
})

test('explicit keyword submission validates the whole batch without rewriting prior entries', t => {
  const f = fixture()
  t.after(() => f.rdb.close())
  const { appendTokenInput, decodeRichSettings } = f.rich
  const [words, tags, groups] = decodeRichSettings({ settingsVersion: 2, settings: [
    { id: 'a', kind: 'token_list', label: 'A', itemValidator: 'text', caseSensitive: true,
      storageFormat: 'delimited_string', delimiter: '|', default: '' },
    { id: 'b', kind: 'token_list', label: 'B', itemValidator: 'text', caseSensitive: false,
      storageFormat: 'array', default: [] },
    wire.settings.find(field => field.id === 'groups'),
  ] })
  const rows = ['Sea']
  assert.equal(appendTokenInput(words, rows, 'sea|Sea\r\nA, B\rC；D\nsea'), 'Sea|sea|A, B|C；D')
  assert.deepEqual(appendTokenInput(tags, rows, 'sea\nA | B, C\na | b, c'), ['Sea', 'A | B, C'])
  assert.equal(appendTokenInput(words, [], 'a\nb\n'), 'a|b')
  for (const delimiter of ',;、，；') {
    const [field] = decodeRichSettings({ settingsVersion: 2, settings: [
      { id: 'a', kind: 'token_list', label: 'A', itemValidator: 'text', caseSensitive: true,
        storageFormat: 'delimited_string', delimiter, default: '' },
    ] })
    assert.equal(appendTokenInput(field, ['a'], 'a' + delimiter + 'b\nc'), ['a', 'b', 'c'].join(delimiter))
  }
  assert.deepEqual(appendTokenInput(tags, [], 'a\r\nb\r\r\n'), ['a', 'b'])
  const limit = Array.from({ length: 128 }, (_, i) => String(i))
  assert.equal(appendTokenInput(words, [], limit.join('\n')), limit.join('|'))
  assert.deepEqual(appendTokenInput(tags, [], limit.join('\n')), limit)
  assert.deepEqual(appendTokenInput(tags, limit, '0\n127'), limit)
  assert.deepEqual(appendTokenInput(groups, rows, 'East_1'), ['Sea', 'East_1'])
  assert.equal(appendTokenInput(groups, rows, 'East\nWest'), undefined)
  for (const input of [' East', 'East ', ...Array.from(',;|、，；', separator => 'East' + separator + 'West')]) {
    assert.equal(appendTokenInput(groups, rows, input), undefined)
  }
  for (const input of ['', ' ', '\n', '\na', '|a', 'a\n\nb', 'a|b|', 'a|b|\n', 'a \nb', 'a\nb ',
    'one||two', 'one\n two', 'one|a\tb', 'one\n' + 'x'.repeat(129),
    limit.join('|')]) {
    assert.equal(appendTokenInput(words, rows, input), undefined)
  }
  assert.deepEqual(rows, ['Sea'])
})

test('rich drafts preserve opaque data, isolate edits and reject invalid, stale and failed writes', t => {
  const f = fixture()
  t.after(() => f.rdb.close())
  const v = f.rich
  assert.equal(v.publicSettingValue('https://example.invalid?author=Alice'), true)
  const fields = v.decodeRichSettings(wire)
  const get = id => fields.find(field => field.id === id)
  const previous = { words: 'sea,,shore', scale: 9, future: ['a', 'b'], order: ['prior', 'coast'] }
  f.store.removeSource('A')
  f.store.importAll({ B: { name: 'keep' }, A: previous })
  f.store.importAll({})
  assert.deepEqual(f.store.exportAll(), { A: previous, B: { name: 'keep' } })
  assert.throws(() => f.store.importAll({ A: { scale: 20 }, B: null }))
  assert.deepEqual(f.store.exportAll(), { A: previous, B: { name: 'keep' } })
  const original = v.sourceSettingsDraft(fields, f.store.loadForSource('A'))
  const draft = v.sourceSettingsDraft(fields, original)
  draft.groups.push('Test')
  assert.deepEqual(original.groups, ['East'])
  assert.deepEqual(f.store.loadForSource('A'), previous)
  assert.deepEqual(v.tokenValue(get('groups'), ['Test', 'test']), ['Test'])
  assert.equal(v.tokenValue(get('words'), ['a', 'a', 'b']), 'a,b')
  assert.equal(v.tokenValue(get('words'), ['a,b']), undefined)
  assert.equal(v.settingCondition(get('headers').enabledWhen, draft, false), true)
  assert.equal(v.settingCondition(get('member').enabledWhen, draft, false), false)
  assert.equal(v.settingCondition(get('member').enabledWhen, draft, true), true)
  assert.equal(v.sourceSettingSummaries(fields, original).syncHint, '分组 · 1')
  assert.equal(v.sourceSettingSummaries(fields, draft).syncHint, '分组 · 2')
  const rows = v.priorityReset(get('order'), draft.order)
  assert.deepEqual(v.priorityReset(get('order'), ['p1:-prior', 'coast']), [...get('order').defaultValue, 'p1:-prior'])
  for (const order of [['2old'], ['a:b'], ['中文'], ['old', 'p1:-old'],
    Array.from({ length: 129 }, (_, i) => 'old' + i)]) {
    assert.equal(v.priorityReset(get('order'), order), undefined)
    f.store.importAll({ C: { order, syncHint: 'legacy', main: 'section', author: 'Alice',
      accessKey: 'opaque', privateKey: 'opaque', signature: 'opaque', auth: 'opaque' } })
    const before = v.sourceSettingsDraft(fields, f.store.editorValues('C', fields))
    f.store.saveForSource('C', { ...before, caption: 'keep', main: 'new', display: 'new', syncHint: 'new' }, fields, before)
    assert.deepEqual(f.store.exportAll().C, { caption: 'keep', order, main: 'section', syncHint: 'legacy', author: 'Alice' })
  }
  assert.deepEqual(rows, [...get('order').defaultValue, 'p1:+prior'])
  assert.equal(v.validRichValue(get('order'), rows), true)
  assert.equal(v.validRichValue(get('lines'), 20), true)
  for (const value of [21, 1, -2, Infinity, NaN, '2']) assert.equal(v.validRichValue(get('lines'), value), false)
  for (const endpoint of ['http://example.invalid', 'https://user@example.invalid', 'https://example.invalid:99999',
    'https://example.invalid?signature=example', 'https://example.invalid?sessionid=example']) {
    assert.equal(v.validSettingUrl(endpoint), false)
  }
  for (const key of ['HOST', 'Cookie', 'aUtHoriZation', 'Origin', 'x-api-key', 'Proxy-Authorization', 'Accept\r']) {
    assert.equal(v.settingPair(key, 'text/plain'), undefined)
  }
  for (const text of ['sessionid=example', 'passwd=example', 'signature=example', 's%65ssionid=example']) {
    assert.equal(v.settingPair('Accept', text), undefined)
    assert.equal(v.publicSettingValue('https://example.invalid?' + text), false)
  }
  assert.equal(v.publicSettingValue('https://example.invalid?q=example'), true)
  assert.equal(v.settingPair('Accept', 'text/plain'), 'k1:accept=text/plain')
  const revision = f.store.revisionForSource('A')
  for (const invalid of [{ lines: 1 }, { headers: ['k1:HOST=x'] }, { endpoint: 'http://example.invalid' }]) {
    assert.throws(() => f.store.saveForSource('A', { ...draft, ...invalid }, fields, original, revision))
  }
  f.failWrite(true)
  assert.throws(() => f.store.saveForSource('A', draft, fields, original, revision), /write failed/)
  assert.deepEqual(f.store.loadForSource('A'), previous)
  f.failWrite(false)
  f.store.saveForSource('A', draft, fields, original, revision)
  assert.throws(() => f.store.saveForSource('A', original, fields, original, revision), /stale/)
  f.store.importAll({ A: { older: 'retained', privateLink: 'https://example.invalid?signature=x' } })
  assert.deepEqual(f.store.exportAll().A, { ...previous, groups: draft.groups, older: 'retained' })
  assert.deepEqual(f.store.exportAll().B, { name: 'keep' })
  f.store.removeSource('B')
  assert.equal(f.store.exportAll().B, undefined)
})
