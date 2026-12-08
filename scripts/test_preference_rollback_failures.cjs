const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.resolve(__dirname, '../entry/src/main/ets/model')

function method(file, owner, name) {
  const tree = ts.createSourceFile(file, fs.readFileSync(path.join(root, file + '.ets'), 'utf8'), ts.ScriptTarget.Latest, true)
  const cls = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === owner)
  const member = cls?.members.find(node => node.name?.getText(tree) === name)
  assert.ok(member, owner + '.' + name)
  const code = ts.transpileModule(`class Subject { ${member.getText(tree)} }; exports.Subject = Subject`, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const out = {}
  new Function('exports', code)(out)
  return new out.Subject()[name].bind(new out.Subject())
}

for (const [file, owner, name, failure] of [
  ['LibraryFilterStore', 'LibraryFilterStore', 'commitWrites', 'library_filter_rollback_failed'],
  ['BackupService', 'BackupService', 'writeBackupPreferenceValues', 'backup_automatic_preferences_rollback_failed'],
]) {
  test(`${owner} attempts every field without flushing an incomplete rollback`, async () => {
    const values = new Map([['one', 'old-one'], ['two', 'old-two']])
    const actions = []
    let restoring = false, flushes = 0
    const store = {
      hasSync: key => values.has(key), getSync: (key, fallback) => values.has(key) ? values.get(key) : fallback,
      async put(key, value) { values.set(key, value) },
      putSync(key, value) { actions.push(['restore', key]); if (key === 'one') throw Error('one restore failed'); values.set(key, value) },
      deleteSync(key) { actions.push(['delete', key]); values.delete(key) },
      async flush() { flushes++; if (!restoring) { restoring = true; throw Error('commit failed') } },
    }
    const invoke = method(file, owner, name)
    const promise = owner === 'LibraryFilterStore'
      ? invoke(store, [{ key: 'one', value: 'new-one' }, { key: 'two', value: 'new-two' }, { key: 'three', value: 'new-three' }])
      : invoke(store, ['one', 'two', 'three'], ['new-one', 'new-two', 'new-three'], failure)
    await assert.rejects(promise, new RegExp(failure))
    assert.deepEqual(actions, [['restore', 'one'], ['restore', 'two'], ['delete', 'three']])
    assert.equal(values.get('one'), 'new-one')
    assert.equal(values.get('two'), 'old-two')
    assert.equal(values.has('three'), false)
    assert.equal(flushes, 1, 'an incomplete rollback must not actively flush mixed values')
  })

  test(`${owner} preserves successful commits and reports failed rollback flushes`, async () => {
    for (const mode of ['success', 'commit-fails', 'rollback-flush-fails']) {
      const values = new Map([['one', 'old-one']])
      let flushes = 0
      const store = {
        hasSync: key => values.has(key), getSync: (key, fallback) => values.has(key) ? values.get(key) : fallback,
        async put(key, value) { values.set(key, value) }, putSync(key, value) { values.set(key, value) },
        deleteSync(key) { values.delete(key) },
        async flush() { flushes++; if (mode !== 'success' && (flushes === 1 || mode === 'rollback-flush-fails')) {
          throw Error(flushes === 1 ? 'commit failed' : 'rollback flush failed')
        } },
      }
      const invoke = method(file, owner, name)
      const promise = owner === 'LibraryFilterStore'
        ? invoke(store, [{ key: 'one', value: 'new-one' }, { key: 'two', value: 'new-two' }])
        : invoke(store, ['one', 'two'], ['new-one', 'new-two'], failure)
      if (mode === 'success') {
        await promise
        assert.deepEqual([...values], [['one', 'new-one'], ['two', 'new-two']])
        assert.equal(flushes, 1)
      } else {
        await assert.rejects(promise, new RegExp(mode === 'commit-fails' ? 'commit failed' : failure))
        assert.deepEqual([...values], [['one', 'old-one']])
        assert.equal(flushes, 2)
      }
    }
  })
}

test('library update preferences attempt every restoration without flushing a partial snapshot', async () => {
  const source = fs.readFileSync(path.join(root, 'LibraryUpdatePreferencesStore.ets'), 'utf8')
  const code = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const out = {}
  new Function('exports', 'require', code)(out, name => name === '@kit.ArkData' ? { preferences: {} } :
    { AppStrings: { get: key => key } })
  const first = 'libraryUpdate.autoCheckEnabled', second = 'libraryUpdate.intervalHours'
  const values = new Map([[first, false], [second, 12]])
  const restored = []
  let restoring = false, flushes = 0
  const store = {
    has: async key => values.has(key), get: async (key, fallback) => values.has(key) ? values.get(key) : fallback,
    put: async (key, value) => {
      if (restoring) { restored.push(key); if (key === first) throw Error('restore failed') }
      values.set(key, value)
    },
    delete: async key => { if (restoring) restored.push(key); values.delete(key) },
    flush: async () => { flushes++; if (flushes === 1) { restoring = true; throw Error('flush failed') } },
  }
  const preferences = new out.LibraryUpdatePreferencesStore({})
  preferences.preferences = async () => store
  await assert.rejects(preferences.save({ autoCheckEnabled: true, intervalHours: 24, foregroundOnly: true, failureCount: 0 }),
    /library_update_preferences_restore_failed/)
  assert.ok(restored.includes(second), 'remaining fields must still be restored')
  assert.equal(values.get(second), 12)
  assert.equal(flushes, 1, 'an incomplete rollback must not flush a mixed snapshot')
  for (const mode of ['success', 'commit-fails', 'rollback-flush-fails']) {
    const data = new Map([[first, false], [second, 12]])
    let calls = 0
    preferences.preferences = async () => ({
      has: async key => data.has(key), get: async (key, fallback) => data.has(key) ? data.get(key) : fallback,
      put: async (key, value) => { data.set(key, value) }, delete: async key => { data.delete(key) },
      flush: async () => {
        calls++
        if (mode !== 'success' && (calls === 1 || mode === 'rollback-flush-fails')) {
          throw Error(calls === 1 ? 'commit failed' : 'rollback flush failed')
        }
      },
    })
    const operation = preferences.save({ autoCheckEnabled: true, intervalHours: 24, foregroundOnly: true, failureCount: 0 })
    if (mode === 'success') {
      await operation
      assert.equal(data.get(first), true)
      assert.equal(calls, 1)
    } else {
      await assert.rejects(operation, mode === 'commit-fails' ? /commit failed/ : /library_update_preferences_restore_failed/)
      assert.deepEqual([...data], [[first, false], [second, 12]])
      assert.equal(calls, 2)
    }
  }
})

test('remote server rollback does not flush if preference or secure credential restoration fails', async () => {
  const file = 'RemoteServerStore'
  const tree = ts.createSourceFile(file, fs.readFileSync(path.join(root, file + '.ets'), 'utf8'), ts.ScriptTarget.Latest, true)
  const owner = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === file)
  const member = owner.members.find(node => node.name?.getText(tree) === 'commitStoredState')
  const code = ts.transpileModule(`class Subject { ${member.getText(tree)} }; exports.Subject = Subject`, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const out = {}
  new Function('exports', 'DiagnosticLogger', code)(out, { error() {} })
  for (const failedOwner of ['preference', 'credential', 'none', 'flush', 'success']) {
    const values = new Map([['one', 'old-one'], ['two', 'old-two'], ['legacy', 'old-legacy']])
    let restoring = false, flushes = 0, secret = 'old-secret'
    const restored = []
    const store = {
      has: async key => values.has(key), get: async (key, fallback) => values.has(key) ? values.get(key) : fallback,
      put: async (key, value) => {
        if (restoring) { restored.push(key); if (failedOwner === 'preference' && key === 'one') throw Error('restore failed') }
        values.set(key, value)
      },
      delete: async key => { if (restoring) restored.push(key); values.delete(key) },
      flush: async () => {
        flushes++
        if (failedOwner !== 'success' && (flushes === 1 || failedOwner === 'flush')) {
          restoring = true
          throw Error(flushes === 1 ? 'commit flush failed' : 'rollback flush failed')
        }
      },
    }
    const subject = new out.Subject()
    subject.readCredentialAssetPayload = async () => secret
    subject.saveSecureCredential = async () => { secret = 'new-secret'; values.delete('legacy') }
    subject.writeCredentialAsset = async (_kind, _ref, value) => {
      if (failedOwner === 'credential') throw Error('asset restore failed')
      secret = value
    }
    const operation = subject.commitStoredState(store, 'komga', 'legacy', 'ref', 'new-secret', [
      { key: 'one', value: 'new-one' }, { key: 'two', value: 'new-two' },
    ])
    if (failedOwner === 'success') {
      await operation
      assert.equal(values.get('one'), 'new-one')
      assert.equal(secret, 'new-secret')
      assert.equal(flushes, 1)
      continue
    }
    await assert.rejects(operation, failedOwner === 'none' ? /commit flush failed/ : /remote_server_state_restore_failed/)
    assert.ok(restored.includes('two') && restored.includes('legacy'))
    assert.equal(values.get('two'), 'old-two')
    assert.equal(flushes, failedOwner === 'none' || failedOwner === 'flush' ? 2 : 1,
      'failed restoration must not actively flush a mixed state')
  }
})
