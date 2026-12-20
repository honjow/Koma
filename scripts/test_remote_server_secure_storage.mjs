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
const { RemoteServerStore, restoredSuwayomiIdentities } =
  runtime.serverRuntime({ asset, appMembership: { hasProAccess: () => true } })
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

  const serverKey = kind + '.server'
  const configured = metadata.get(serverKey)
  const field = name === 'Opds' ? 'rootUrl' : 'baseUrl'
  for (const changed of [{ [field]: 'https://replacement.invalid' }, { id: kind + '-other' }]) {
    const incoming = { ...saved[i].server, ...changed }
    metadata.set(serverKey, JSON.stringify(incoming))
    const form = name === 'Kavita' ? await store.loadKavitaSettings() : await store['load' + name]()
    assert.equal(form.server[field], incoming[field], name + ' keeps the restored address')
    assert.equal(await store.availability(kind), 'repair', name + ' requires a login for a different server')
    assert.equal(form.credential, undefined)
    assert.equal((await store.exportBackupCredentials())[kind]?.credential, undefined)
  }
  // Old four-provider assets predate ownership checks. The user requires
  // one new sign-in instead of silently associating one with a restored URL.
  const legacy = { ...saved[i].server, credentialRef: kind + '-default-credential' }
  metadata.set(serverKey, JSON.stringify(legacy))
  const savedBytes = entry[1].get('SECRET')
  entry[1].set('SECRET', Buffer.from(JSON.stringify({ ...saved[i].credential, credentialRef: legacy.credentialRef })))
  assert.equal(await store.availability(kind), 'repair', name + ' legacy sign-in')
  entry[1].set('SECRET', savedBytes)
  metadata.set(serverKey, configured)
  assert.equal(await store.availability(kind), 'ready')
  assets.delete(entry[0])
  assert.equal(await store.availability(kind), 'repair')
  const others = providers.filter(other => other !== name).map(other => other.toLowerCase())
  assert.deepEqual(await Promise.all(others.map(other => store.availability(other))), ['ready', 'ready', 'ready'])
  metadata.set(kind + '.credential', payload)
  assert.equal(await store.availability(kind), 'ready')
  assert.equal(metadata.has(kind + '.credential'), false)
  assert.equal(text(assets.get(entry[0]).get('SECRET')), payload)

  const draft = name === 'Kavita' ? { baseUrl, apiKey: 'test-secret' }
    : name === 'Komga' ? { ...basic, authKind: 'basic' }
      : name === 'Opds' ? { ...basic, rootUrl: baseUrl + '/catalog' } : basic
  const repeated = await store['save' + name](draft)
  assert.equal(repeated.server.credentialRef, saved[i].server.credentialRef, name + ' retains the same login')
  const replacement = await store['save' + name](name === 'Kavita'
    ? { ...draft, apiKey: 'different-secret' } : { ...draft, username: 'another-reader' })
  assert.notEqual(replacement.server.credentialRef, repeated.server.credentialRef)
  metadata.set(serverKey, configured)
  assert.equal(await store.availability(kind), 'repair', name + ' does not reuse another login on the same server')
  const repaired = await store['save' + name](draft)
  assert.equal(await store.availability(kind), 'ready')
  assert.equal((await store['load' + name]()).server.credentialRef, repaired.server.credentialRef)
}

for (const name of providers) {
  await store['clear' + name]()
  assert.equal(await store.availability(name.toLowerCase()), 'missing')
}
assert.equal(assets.size, 0)
// The same host can have different Suwayomi accounts. Neither a password
// rotation nor reconnecting a removed profile should orphan offline progress.
const server = 'https://fixture.invalid/nas'
const suwayomi = await store.saveSuwayomi(server + '/api/graphql/', 'basic', 'owner', 'fixture-private')
assert.equal(suwayomi.server.baseUrl, server)
assert.equal((await store.saveSuwayomi(server, 'basic', '', '')).credential.password, 'fixture-private')
assert.equal((await store.saveSuwayomi(server, 'basic', 'owner', 'rotated-secret')).server.id, suwayomi.server.id)
assert.ok(!JSON.stringify([...metadata]).includes('rotated-secret'))
assert.ok(!JSON.stringify(await store.exportConfiguration()).includes('rotated-secret'))
await assert.rejects(() => store.saveSuwayomi(server + '/other', 'basic', '', ''))
const priorSession = await store.suwayomiClient(suwayomi.server.id)
for (const invalid of ['http://127.0.0.1:0', 'https://[::1]:65536/library']) {
  await assert.rejects(() => store.saveSuwayomi(invalid, 'none', '', ''))
  assert.equal((await store.loadSuwayomi()).credential.password, 'rotated-secret')
}
const ownerConfig = await store.exportConfiguration()
const other = await store.saveSuwayomi(server, 'login', 'different', 'fixture-pass')
assert.notEqual(other.server.id, suwayomi.server.id)
await assert.rejects(() => priorSession.imageHeaders(), e => e.kind === 'credentials')
await assert.rejects(() => store.suwayomiClient(suwayomi.server.id))
assert.equal(assets.size, 1)
// Two accounts on one endpoint can also share an auth method. A restored
// profile must not be able to claim the local Asset just by copying its ID.
const local = await store.exportConfiguration()
// A data-only file from another installation should reconnect only the
// selected owner, even if another account on the same host was active.
const { projectBackup, SuwayomiBackupIds } = runtime.evaluate(runtime.read('model/BackupSelection.ets'), {})
const book = 'suwayomi:' + suwayomi.server.id + ':manga:42'
const queued = 'suwayomi:' + other.server.id + ':manga:43'
const snapshot = { parts: ['shelf'], readingProgress: '{"progress":[]}',
  downloadQueue: JSON.stringify({ entries: [{ comicId: queued }] }) }
const shelf = { comics: [{ id: book, title: queued, sourcePath: book, remoteServerId: suwayomi.server.id, chapters: [] }] }
projectBackup(snapshot, shelf, await store.exportSuwayomiIdentities())
assert.deepEqual(snapshot.suwayomiIdentities.map(row => row.id), [suwayomi.server.id])
assert.equal(snapshot.remoteServers, undefined)
assert.equal(snapshot.downloadQueue, undefined)
const portable = JSON.stringify(snapshot.suwayomiIdentities)
const fresh = restoredSuwayomiIdentities('', '', portable, '', false)
const ids = new SuwayomiBackupIds(fresh)
ids.apply(snapshot, shelf, {}, snapshot.parts)
metadata.set('server.endpoint-identities', JSON.stringify(ids.selected(fresh.unlinked)))
metadata.delete('suwayomi.server')
assert.equal(await store.availability('suwayomi'), 'missing')
assert.equal((await store.saveSuwayomi(server, 'basic', 'owner', 'another')).server.id, suwayomi.server.id)
metadata.set('server.endpoint-identities', local.endpointIdentities)
assert.equal((await store.saveSuwayomi(server, 'login', 'different', 'fixture-pass')).server.id, other.server.id)
const collision = JSON.stringify({ ...other.server, accountKey: suwayomi.server.accountKey })
metadata.set('suwayomi.server', collision)
assert.equal(await store.availability('suwayomi'), 'repair')
metadata.set('suwayomi.server', local.suwayomiServer)
assert.throws(() => restoredSuwayomiIdentities(local.endpointIdentities, local.suwayomiServer, '', collision))
// Selecting only servers must keep a later account reachable on reconnect,
// including when the same owner was assigned a different ID on another device.
const incoming = JSON.stringify({ ...suwayomi.server, id: 'suwayomi-other-device' })
const restored = restoredSuwayomiIdentities(local.endpointIdentities, local.suwayomiServer, '', incoming)
assert.equal(JSON.parse(restored.suwayomiServer).id, suwayomi.server.id)
metadata.set('server.endpoint-identities', restored.endpointIdentities)
metadata.set('suwayomi.server', restored.suwayomiServer)
assert.equal((await store.loadSuwayomi()).credential, undefined)
assert.equal((await store.saveSuwayomi(server, 'login', 'different', 'next-secret')).server.id, other.server.id)
assert.equal(JSON.parse(restoredSuwayomiIdentities(local.endpointIdentities, local.suwayomiServer,
  ownerConfig.endpointIdentities, ownerConfig.suwayomiServer).endpointIdentities).length,
  JSON.parse(local.endpointIdentities).length)
assets.clear()
assert.equal(await store.availability('suwayomi'), 'repair')
assert.equal((await store.loadSuwayomi()).server.id, other.server.id)
await store.clearSuwayomi()
assert.equal((await store.saveSuwayomi(server, 'basic', 'owner', 'new-secret')).server.id, suwayomi.server.id)
await store.clearSuwayomi()
assert.equal(assets.size, 0)

// A successful SIMPLE_LOGIN rotates Jetty's session cookie. NetworkKit's
// cookies field need not contain the Set-Cookie line on the form or the 303.
// Device 197 rejected that 303 with 2300047 under maxRedirects=0. Exercise
// the actual stop decision instead of assuming this option returns a response.
const calls = []
const replies = [
  { responseCode: 200, result: '<input name="csrf-token" value="token-1">',
    header: { 'Set-Cookie': ['other=unused', 'JSESSIONID=first; Path=/; HttpOnly'] }, cookies: '' },
  { responseCode: 303, result: '', header: { 'set-cookie': 'JSESSIONID=rotated; Path=/; HttpOnly' }, cookies: 'JSESSIONID=first' },
  { responseCode: 200, result: '{"data":{"result":{"nodes":[]}}}', header: {} },
]
const { HarmonyHttpAdapter } = runtime.serverRuntime({ http: {
  RequestMethod: { GET: 'GET', POST: 'POST' }, HttpDataType: { STRING: 'string' },
  HttpProtocol: { HTTP1_1: 0 },
  InterceptorType: { REDIRECTION: 'REDIRECTION' },
  HttpInterceptorChain: class {
    addChain([stop]) { this.stop = stop; return true }
    apply(request) { request.stop = this.stop; return true }
  },
  createHttp: () => ({ async request(url, options) {
    const reply = replies.shift()
    const redirect = reply.responseCode === 303
    if (redirect && options.maxRedirects === 0) throw Object.assign(new Error('redirect limit'), { code: 2300047 })
    if (redirect) {
      assert.equal(this.stop.interceptorType, 'REDIRECTION')
      assert.equal(await this.stop.interceptorHandle({ url }, reply), false, 'form POST must never be forwarded')
    } else assert.equal(options.maxRedirects, 0)
    calls.push([url, options.header.Cookie])
    return reply
  }, destroy() {} }),
} })
const account = await store.saveSuwayomi(server, 'simple', 'reader', 'fixture')
const client = new runtime.globals.SuwayomiClient(account, new HarmonyHttpAdapter('Suwayomi'))
assert.deepEqual(await client.categories(), [])
assert.deepEqual(calls, [
  [server + '/login.html', undefined], [server + '/login.html', 'JSESSIONID=first'],
  [server + '/api/graphql', 'JSESSIONID=rotated'],
])
assert.deepEqual(await client.imageHeaders(), { cookie: 'JSESSIONID=rotated' })
await store.clearSuwayomi()
console.log('PASS remote server credential storage, migration and independent availability')
