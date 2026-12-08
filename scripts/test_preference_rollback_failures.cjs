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
