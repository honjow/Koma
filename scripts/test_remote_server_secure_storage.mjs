import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import runtime from './remote_server_fixture.cjs'

// 3a810d9f8 moved the group into the app declaration. Check the actual
// AssetStore requests against that declaration, including a missing key
// and a legacy preference. test_backup_local_storage covers the separate
// plaintext/encrypted backup boundaries.
const { app } = JSON.parse(readFileSync(new URL('../AppScope/app.json5', import.meta.url), 'utf8'))
const metadata = new Map()
const assets = new Map()
const text = bytes => Buffer.from(bytes).toString('utf8')
function id(query) {
  const group = text(query.get('GROUP_ID'))
  assert.ok(app.assetAccessGroups.includes(group))
  assert.equal(group, 'koma_remote_server_credentials')
  return text(query.get('ALIAS'))
}
const tags = ['ALIAS', 'GROUP_ID', 'DATA_LABEL_CRITICAL_1', 'DATA_LABEL_CRITICAL_2', 'SECRET',
  'RETURN_TYPE', 'RETURN_LIMIT', 'CONFLICT_RESOLUTION', 'ACCESSIBILITY']
const asset = {
  Tag: Object.fromEntries(tags.map(k => [k, k])),
  Accessibility: { DEVICE_FIRST_UNLOCKED: 1 }, ConflictResolution: { OVERWRITE: 1 }, ReturnType: { ALL: 1 },
  async add(values) { assets.set(id(values), values) },
  async query(query) {
    const values = assets.get(id(query))
    if (!values) return []
    for (const tag of ['DATA_LABEL_CRITICAL_1', 'DATA_LABEL_CRITICAL_2']) {
      assert.deepEqual(query.get(tag), values.get(tag))
    }
    return [values]
  },
  async remove(query) { assets.delete(id(query)) },
}
const { RemoteServerStore } = runtime.serverRuntime({ asset, appMembership: { hasProAccess: () => true } })
const store = new RemoteServerStore({ filesDir: 'private-library-test' })
store.preferences = async () => ({
  async has(key) { return metadata.has(key) },
  async get(key, fallback) { return metadata.get(key) ?? fallback },
  async put(key, value) {
    assert.ok(!key.endsWith('.credential'))
    metadata.set(key, value)
  },
  async delete(key) { metadata.delete(key) },
  async flush() {},
})

const baseUrl = 'https://fixture.invalid'
const basic = { baseUrl, username: 'reader', password: 'test-password' }
const saved = await Promise.all([
  store.saveKomga({ ...basic, authKind: 'basic' }),
  store.saveKavita({ baseUrl, apiKey: 'test-secret' }),
  store.saveWebDav(basic),
  store.saveOpds({ ...basic, rootUrl: baseUrl + '/catalog' }),
])
const providers = ['Komga', 'Kavita', 'WebDav', 'Opds']
assert.equal(assets.size, providers.length)
for (const [i, name] of providers.entries()) {
  const kind = name.toLowerCase()
  const entry = Array.from(assets.entries()).find(([, attrs]) => text(attrs.get('DATA_LABEL_CRITICAL_1')) === kind)
  const payload = text(entry[1].get('SECRET'))
  assert.equal(JSON.parse(payload).credentialRef, saved[i].server.credentialRef)
  // Compare the persisted JSON. Optional, undefined ArkTS fields are omitted on disk.
  const loaded = (await store['load' + name]()).credential
  assert.deepEqual(JSON.parse(JSON.stringify(loaded)), JSON.parse(payload))
  assert.deepEqual(JSON.parse(payload), JSON.parse(JSON.stringify(saved[i].credential)))
  const plain = JSON.stringify(await store.exportConfiguration())
  assert.ok(!plain.includes(JSON.parse(payload).basicToken ?? JSON.parse(payload).apiKey))

  assets.delete(entry[0])
  assert.equal(await store.availability(kind), 'repair')
  const others = providers.filter(other => other !== name).map(other => other.toLowerCase())
  assert.deepEqual(await Promise.all(others.map(other => store.availability(other))), ['ready', 'ready', 'ready'])
  metadata.set(kind + '.credential', payload)
  assert.equal(await store.availability(kind), 'ready')
  assert.equal(metadata.has(kind + '.credential'), false)
  assert.equal(text(assets.get(entry[0]).get('SECRET')), payload)
}

for (const name of providers) {
  await store['clear' + name]()
  assert.equal(await store.availability(name.toLowerCase()), 'missing')
}
assert.equal(assets.size, 0)
console.log('PASS remote server credential storage, migration and independent availability')
