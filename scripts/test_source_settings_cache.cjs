const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH || '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const { fixture } = require('./source_settings_fixture.cjs')
const root = path.join(__dirname, '../entry/src/main/ets/sourceRuntime')
test('restored source filters keep supported choices and reject unknown saved formats', t => {
  const f = fixture()
  t.after(() => f.rdb.close())
  const filters = f.filters()
  filters.configure({ filesDir: '/app' })
  filters.importAll({ A: { browse: { enabled: false, oldChoice: 'old', invalid: { nested: true } } } })
  assert.deepEqual(filters.exportAll(), { A: { browse: { enabled: false, oldChoice: 'old' } } })
  assert.deepEqual(filters.loadForSource('A', 'browse', [{ id: 'enabled', type: 'check' }]), { enabled: false })
  const name = '/app/source-runtime/source-filter-preferences.json'
  const invalid = JSON.stringify({ schemaVersion: 999, sources: {} })
  f.disk.set(name, invalid)
  assert.throws(() => filters.exportAll(), /source_filter_preferences_invalid/)
  assert.equal(f.disk.get(name), invalid)
})

test('UUID-list settings reject an invalid edit without overwriting the saved source settings', () => {
  const f = fixture(), api = f.exports
  const [groups] = api.normalizeSourceSettingDescriptors({ ok: true, data: { settings: [{
    id: 'blockedGroups_en', kind: 'string', label: 'Groups', default: '',
    validation: { kind: 'uuid_list', message: 'The text contains invalid UUIDs' },
  }] } })
  const uuid = '06a9fecb-b608-4f19-b93c-7caab06b7f44'
  assert.equal(groups.supported, true)
  for (const value of ['', '  ', uuid, ` ${uuid}, ${uuid} `]) {
    assert.equal(api.sourceSettingValidationError(groups, value), undefined)
  }
  for (const value of [uuid.toUpperCase(), `${uuid},`, `,${uuid}`, 'not-a-uuid']) {
    assert.equal(api.sourceSettingValidationError(groups, value), 'The text contains invalid UUIDs')
  }
  const revision = f.store.revisionForSource('A'), before = f.disk.get(f.file)
  assert.throws(() => f.store.saveForSource('A', { blockedGroups_en: `${uuid},` }, [groups]), /source_settings_invalid_value/)
  assert.equal(f.disk.get(f.file), before)
  assert.equal(f.store.revisionForSource('A'), revision)
  f.store.saveForSource('A', { blockedGroups_en: uuid }, [groups])
  assert.equal(f.store.loadForSource('A').blockedGroups_en, uuid)
})

test('positive-integer text settings follow Kotlin Int parsing and reject the entire invalid save', () => {
  const f = fixture(), api = f.exports, message = '请输入不小于 1 的正整数。'
  const [descriptor] = api.normalizeSourceSettingDescriptors({ ok: true, data: { settings: [{
    id: 'blacklistMaxScanPages', kind: 'text', label: '扫描页数', default: '5',
    validation: { kind: 'positive_integer', message },
  }] } })
  assert.deepEqual(descriptor.validation, { kind: 'positive_integer', message })
  // Original kotlin-stdlib StringsKt.toIntOrNull oracle; no trim, ASCII-only
  // shortcut, parseFloat, or supplementary-plane codepoint interpretation.
  for (const value of ['1', '+1', '01', '2147483647', '١', '１', '+٠١', '0000000000000000001']) {
    assert.equal(api.sourceSettingValidationError(descriptor, value), undefined, value)
    f.store.saveForSource('A', { blacklistMaxScanPages: value }, [descriptor])
    assert.equal(f.store.loadForSource('A').blacklistMaxScanPages, value)
  }
  const before = f.disk.get(f.file), revision = f.store.revisionForSource('A')
  for (const value of ['', ' 1', '1 ', '-1', '-0', '0', '2147483648', '𝟙', '1_0', '1.0', '+', 1, true]) {
    assert.equal(api.sourceSettingValidationError(descriptor, value), message, String(value))
    assert.throws(() => f.store.saveForSource('A', { blacklistMaxScanPages: value }, [descriptor]),
      /source_settings_invalid_value/)
    assert.equal(f.disk.get(f.file), before)
    assert.equal(f.store.revisionForSource('A'), revision)
  }
  assert.equal(api.sourceSettingValidationError({ ...descriptor, validation: undefined }, 'arbitrary text'), undefined)
})

function formMethods(names) {
  const input = fs.readFileSync(path.join(root, '../components/SourceSettingsSheetContent.ets'), 'utf8')
    .replace('export struct SourceSettingsSheetContent', 'export class SourceSettingsSheetContent')
  const tree = ts.createSourceFile('settings-form', input, ts.ScriptTarget.Latest, true)
  const owner = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'SourceSettingsSheetContent')
  const methods = names.map(name => {
    const method = owner.members.find(node => node.name?.text === name)
    // Execute the destination content without the ArkUI shell or any by-value builder helpers.
    if (name === 'Destination') return `Destination(name, scroller) ${method.body.statements.find(ts.isBlock).getText(tree)}`
    return method.getText(tree)
  }).join('\n')
    .replace(/@Computed\s*/g, '')
  return ts.transpileModule(`export class Form { ${methods} }`, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
}

test('an open settings editor reads the current localized field until it disappears', () => {
  const exports = {}, rendered = []
  new Function('exports', 'SourceSettingsEditor', formMethods(['displayDescriptors', 'findField', 'destinationTitle', 'Destination']))(
    exports, ({ field }) => rendered.push([field.label, field.options[0].label]))
  const field = { id: 'keywords', kind: 'token_list', label: 'Keywords', options: [{ id: 'sea', label: 'Sea' }] }
  const form = Object.assign(new exports.Form(), { settingDescriptors: [], localizedDescriptors: [field], settingDraft: {} })
  const route = 'Setting/keywords', scroller = {}
  form.Destination(route, scroller)
  form.localizedDescriptors = [{ ...field, label: '关键词', options: [{ id: 'sea', label: '海' }] }]
  assert.equal(form.destinationTitle(route), '关键词')
  form.Destination(route, scroller)
  form.localizedDescriptors = []
  form.Destination(route, scroller)
  assert.deepEqual(rendered, [['Keywords', 'Sea'], ['关键词', '海']])
})

test('outgoing settings pages tolerate missing fields and ignore late edits', t => {
  const f = fixture()
  t.after(() => f.rdb.close())
  const exports = {}
  const js = formMethods(['displayDescriptors', 'findField', 'destinationTitle', 'destinationSubtitle',
    'children', 'fieldEnabled', 'editableField', 'changeField', 'resetField'])
  new Function('exports', 't', 'formChildren', 'sourceSettingIsVisible', 'settingCondition', js)(
    exports, key => key, f.rich.formChildren, f.exports.sourceSettingIsVisible, f.rich.settingCondition)
  const page = { id: 'prefs', kind: 'subpage', label: 'Preferences', children: ['keywords'] }
  const words = { id: 'keywords', kind: 'token_list', label: 'Keywords', defaultValue: [] }
  const form = Object.assign(new exports.Form(), { mounted: true, active: true, localizedDescriptors: [],
    settingDescriptors: [page, words], settingDraft: {}, updateSettingValue(id, value) { this.settingDraft[id] = value } })
  const route = 'Setting/keywords'
  assert.equal(form.destinationTitle(route), 'Keywords')
  assert.deepEqual(form.children(page), [words])
  form.changeField('keywords', ['kept'])
  for (const remaining of [[page], [], undefined]) {
    form.settingDescriptors = remaining
    assert.equal(form.destinationTitle(route), 'source_pkg_settings_title')
    assert.equal(form.destinationSubtitle(route), undefined)
    assert.deepEqual(form.children(page), [])
    form.changeField('keywords', ['late'])
    form.resetField('keywords')
  }
  form.active = false
  form.settingDescriptors = [page, words]
  form.changeField('keywords', ['closed'])
  assert.deepEqual(form.settingDraft, { keywords: ['kept'] })
})

test('a cancelled account lookup cannot undo a newer login or update a dismissed sheet', async () => {
  const pending = []
  class Account {
    localStatus() { return new Promise((resolve, reject) => pending.push({ resolve, reject })) }
    cancel() { this.cancelled = true }
    isCurrent() { return !this.cancelled }
  }
  const exports = {}
  new Function('exports', 'SourceAuthenticationService', 'controlFeedback', formMethods(['refreshAccount']))(
    exports, Account, () => ({}))
  const form = Object.assign(new exports.Form(), { mounted: true, active: true, authenticationAvailable: true,
    settingsSourceId: 'A', displayDescriptors: [{ enabledWhen: { authenticated: true } }],
    getUIContext: () => ({ animateTo: (_opts, change) => change() }) })
  const first = form.refreshAccount()
  const second = form.refreshAccount()
  pending[1].resolve(true)
  await second
  assert.equal(form.authenticated, true)
  pending[0].reject(Error('cancelled'))
  await first
  assert.equal(form.authenticated, true)
  const last = form.refreshAccount()
  form.active = false
  pending[2].reject(Error('closed'))
  await last
  assert.equal(form.authenticated, true)
})

test('the source settings form disables saving when either UUID field is invalid', () => {
  const f = fixture(), api = f.exports
  const js = formMethods(['displayDescriptors', 'settingValidationError', 'hasInvalidSettings', 'showSettingsToast',
    'saveSettings', 'clearSavedSettings'])
  const exports = {}, events = []
  const popupExports = {}
  const popupJs = ts.transpileModule(fs.readFileSync(path.join(root, '../theme/KomaPopupOptions.ets'), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  new Function('exports', 'require', popupJs)(popupExports, () => ({ deviceInfo: { apiAvailable: () => false } }))
  new Function('exports', 'sourceSettingValidationError', 'appSourceSettingsStore', 't', 'komaToastOptions', 'DiagnosticLogger', js)(exports,
    api.sourceSettingValidationError, f.store, key => key, popupExports.komaToastOptions, { warn() {} })
  const descriptors = api.normalizeSourceSettingDescriptors({ ok: true, data: { settings: ['groups','uploaders'].map(id => ({
    id, kind: 'string', label: id, default: '', validation: { kind: 'uuid_list', message: 'invalid' },
  })) } })
  const form = new exports.Form()
  Object.assign(form, { settingsSourceId: 'A', settingDescriptors: descriptors, localizedDescriptors: [],
    settingDraft: { groups: 'bad', uploaders: '' }, getUIContext: () => ({ getPromptAction: () => ({ showToast() {} }) }),
    onSaved: value => events.push(value), onClose: () => events.push('closed') })
  const before = f.disk.get(f.file)
  assert.equal(form.settingValidationError(descriptors[0]), 'source_pkg_invalid_uuid_list')
  assert.equal(form.settingValidationError(descriptors[1]), undefined)
  assert.equal(form.hasInvalidSettings(), true)
  form.saveSettings()
  assert.equal(f.disk.get(f.file), before)
  assert.deepEqual(events, [])
  form.settingDraft = { groups: '06a9fecb-b608-4f19-b93c-7caab06b7f44', uploaders: '' }
  assert.equal(form.hasInvalidSettings(), false)
  form.saveSettings()
  assert.equal(f.store.loadForSource('A').groups, form.settingDraft.groups)
  assert.deepEqual(events, [false, 'closed'])
  events.length = 0
  form.getUIContext = () => ({ getPromptAction: () => ({ showToast() { throw Error('toast unavailable') } }) })
  form.settingDraft = { groups: '', uploaders: '' }
  assert.doesNotThrow(() => form.saveSettings())
  assert.equal(f.store.loadForSource('A').groups, '')
  assert.deepEqual(events, [false, 'closed'])
  events.length = 0
  assert.doesNotThrow(() => form.clearSavedSettings())
  assert.deepEqual(f.store.loadForSource('A'), {})
  assert.deepEqual(events, [true, 'closed'])
  events.length = 0
  form.regexCheckFailed = true
  assert.doesNotThrow(() => form.saveSettings())
  assert.deepEqual(f.store.loadForSource('A'), {})
  assert.deepEqual(events, [])
  form.regexCheckFailed = false
  form.regexCheckDescriptor = {}
  form.regexValidatedSourceId = 'different-source'
  assert.doesNotThrow(() => form.saveSettings())
  assert.deepEqual(f.store.loadForSource('A'), {})
  assert.deepEqual(events, [])
})

test('descriptor requests carry only the current source public snapshot without migrating it, and unreadable differs from empty', async () => {
  const f = fixture(), api = f.exports
  f.disk.set(f.file, JSON.stringify({ schemaVersion: 1, sources: {
    A: { defaultContentRating: 'safe', api_token: 'fixture-only', selected: ['one'] },
    B: { defaultContentRating: 'erotica' },
  } }))
  const before = f.disk.get(f.file)
  assert.equal(api.appSourceSettingsStore.descriptorValuesForSource('A'), undefined)
  api.appSourceSettingsStore.configure({ filesDir: '/app' })
  const entry = { capabilities: ['settings'] }
  const registry = { lookup: () => ({ entry }) }
  const revision = api.appSourceSettingsStore.revisionForSource('A')
  api.fetchSourceSettingDescriptors(registry, 'A')
  await api.loadSourceSettingsDescriptorsAsync(registry, 'A')
  for (const request of f.requests) {
    assert.equal(request.sourceId, 'A')
    assert.deepEqual(request.settings, {})
    assert.deepEqual(request.args.settingValues, { defaultContentRating: 'safe', selected: ['one'] })
    assert.equal(request.hostHints.network, false)
  }
  f.requests[0].args.settingValues.selected.push('outside')
  assert.deepEqual(api.appSourceSettingsStore.loadForSource('A').selected, ['one'])
  assert.equal(api.appSourceSettingsStore.revisionForSource('A'), revision)
  assert.equal(f.disk.get(f.file), before)
  await api.loadSourceSettingsDescriptorsAsync(registry, 'missing')
  assert.deepEqual(f.requests.at(-1).args.settingValues, {})
  f.disk.set(f.file, '{'); api.appSourceSettingsStore.invalidateCachedDocument()
  const result = await api.loadSourceSettingsDescriptorsAsync(registry, 'A')
  assert.equal(result.ready, true)
  assert(!Object.hasOwn(f.requests.at(-1).args, 'settingValues'))
  assert.throws(() => api.appSourceSettingsStore.loadForSource('A'), /source_settings_invalid/)
  assert.equal(f.disk.get(f.file), '{')
})

test('settings readers reuse one committed snapshot, cannot mutate it, and failed writes do not publish or advance revision', () => {
  const f = fixture(), revision = f.store.revisionForSource('A')
  f.store.loadForSource('A').tags.push('outside')
  f.store.exportAll().A.tags.push('outside-export')
  f.store.configure({ filesDir: '/app' })
  assert.deepEqual(f.store.loadForSource('A'), { tags: ['one'], enabled: false })
  assert.equal(f.reads(), 1)
  f.failWrite(true)
  assert.throws(() => f.store.saveForSource('A', { enabled: true }), /write failed/)
  assert.equal(f.store.revisionForSource('A'), revision)
  assert.deepEqual(f.store.loadForSource('A'), { tags: ['one'], enabled: false })
  f.failWrite(false); f.store.saveForSource('A', { enabled: true })
  assert.notEqual(f.store.revisionForSource('A'), revision)
  assert.deepEqual(f.store.loadForSource('A'), { enabled: true }); assert.equal(f.reads(), 1)
  f.store.importAll({ B: { enabled: false, api_token: 'fixture-only' } })
  // An older partial backup cannot authorize deletion of A. Only explicit
  // removal should produce the original B-only snapshot, still without secrets.
  assert.deepEqual(f.store.exportAll(), { A: { enabled: true }, B: { enabled: false } })
  f.store.removeSource('A')
  assert.deepEqual(f.store.exportAll(), { B: { enabled: false } })
})

test('raw removal rollback invalidates the snapshot; malformed reads stay errors and can recover without an empty success', () => {
  const f = fixture()
  f.store.loadForSource('A'); f.store.removeSource('A')
  const text = fs.readFileSync(path.join(root, 'SourceRuntimeAppRegistry.ets'), 'utf8')
  const tree = ts.createSourceFile('registry', text, ts.ScriptTarget.Latest, true)
  const fn = tree.statements.find(n => ts.isFunctionDeclaration(n) && n.name?.text === 'restoreSourceRemovePreferences')
  const js = ts.transpileModule(fn.getText(tree), { compilerOptions: { target: ts.ScriptTarget.ES2020 } }).outputText
  const rollback = new Function('fs', 'writeAppTextFile', 'appSourceSettingsStore', 'usesSourceConfigurationDatabase', 'joinSourceRuntimePath',
    js + ';return restoreSourceRemovePreferences')(f.io, f.writeAppTextFile, f.store, () => false, path.posix.join)
  rollback('/app', [{ path: 'source-runtime/source-settings.json', exists: true, content: f.original }])
  const readsAfterRollbackVerification = f.reads()
  assert.deepEqual(f.store.loadForSource('A'), { tags: ['one'], enabled: false })
  // The pre-existing raw rollback verifies its file too; the next owner read
  // must reload once rather than reusing the newer removed-source snapshot.
  assert.equal(f.reads(), readsAfterRollbackVerification + 1)
  f.disk.set(f.file, '{'); f.store.invalidateCachedDocument()
  assert.throws(() => f.store.loadForSource('A'), /source_settings_invalid/)
  f.disk.set(f.file, f.original)
  assert.deepEqual(f.store.loadForSource('A'), { tags: ['one'], enabled: false })
})
