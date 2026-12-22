const assert = require('node:assert/strict')
const { globals, read, withoutImports, evaluate, serverRuntime } = require('./remote_server_fixture.cjs')
const production = serverRuntime()

function fixture() {
  const metadata = new Map(), secrets = new Map()
  let writes = 0
  const prefs = {
    async has(key) { return metadata.has(key) },
    async get(key, fallback) { return metadata.get(key) ?? fallback },
    async put(key, value) { writes++; metadata.set(key, value) },
    async delete(key) { writes++; metadata.delete(key) },
    async flush() {},
  }
  const store = new production.RemoteServerStore({})
  store.preferences = async () => prefs
  store.readCredentialAssetPayload = async (kind, ref) => secrets.get(`${kind}:${ref}`)
  store.writeCredentialAsset = async (kind, ref, value) => { writes++; secrets.set(`${kind}:${ref}`, value) }
  store.deleteCredentialAsset = async (kind, ref) => { writes++; secrets.delete(`${kind}:${ref}`) }
  return { store, metadata, secrets, prefs, writes: () => writes }
}
function pageClass(name) {
  const source = read(`pages/${name}ServerPage.ets`)
  const prefix = source.slice(0, source.indexOf('  @Builder')) + '\n}'
  const plain = withoutImports(prefix)
    .replace('@ComponentV2', '').replace(/@(?:Local|Param|Provider\([^)]*\)) /g, '').replace('export struct', 'export class')
  const klass = evaluate(plain, {
    ...globals, ...production, connectLanguageState: () => ({}),
    openKomaBlockingLoading: async (context, message) => context.openLoading(message),
  })[`${name}ServerPage`]
  const callbacks = [...source.matchAll(/change: \(value: string\) => \{([\s\S]*?)\n\s*\} \}/g)]
    .map(match => evaluate(`export function edit(value: string) {${match[1]}\n}`, {}).edit)
  assert.ok(callbacks.length >= 2, `${name}: extract actual field callbacks`)
  return { klass, callbacks }
}
function deferred() {
  let resolve
  const promise = new Promise(done => { resolve = done })
  return { promise, resolve }
}
const protocols = [
  { name: 'Komga', kind: 'komga', url: 'baseUrl', urlError: 'komga_error_missing_server_url', basic: true },
  { name: 'Kavita', kind: 'kavita', url: 'baseUrl', urlError: 'kavita_error_missing_server_url' },
  { name: 'WebDav', kind: 'webdav', url: 'baseUrl', urlError: 'webdav_error_missing_server_url', basic: true },
  { name: 'Opds', kind: 'opds', url: 'rootUrl', urlError: 'opds_error_missing_catalog_url', basic: true },
]
async function run() {
  for (const protocol of protocols) {
    const { name, kind, url, urlError, basic } = protocol
    const f = fixture(), { klass, callbacks } = pageClass(name)
    let calls = 0, mode = 'success', gate
    const requests = []
    f.store[`create${name}Client`] = record => {
      const request = async () => {
        calls++
        if (mode === 'failure') throw new Error('raw network error must not appear')
        if (gate) await gate.promise
        return name === 'Opds' ? { version: globals.OpdsVersion.OPDS_2, navigation: [], publications: [] } : []
      }
      if (name === 'Komga') {
        return new globals.KomgaClient({ ...record, http: { async request(input) {
          await request()
          const url = new URL(input.url)
          requests.push([input.method, url.pathname, url.searchParams.get('page')])
          if (url.pathname === '/service/api/v1/libraries') return { status: 200, body: '[{"id":"a","name":"A"}]' }
          if (mode === 'series-denied') return { status: 403, body: 'private response' }
          if (mode === 'login-page') return { status: 200, body: '<html>private login</html>' }
          if (mode === 'legacy' && input.method === 'POST') return { status: 405, body: '' }
          return { status: 200, body: '{"content":[],"last":true}' }
        } } })
      }
      return { listLibraries: request, propfind: (path, depth) => {
        // A server with Depth 0 access alone cannot open the browser's first screen.
        assert.deepEqual(path, [])
        assert.equal(depth, 1)
        return request()
      }, fetchCatalog: request }
    }
    const makePage = () => {
      const page = new klass()
      page.store = () => f.store
      page.showToast = () => {}
      page.loadingMessages = []
      page.getUIContext = () => ({
        openLoading(message) {
          page.loadingMessages.push(message)
          return () => { page.loadingMessages.splice(page.loadingMessages.indexOf(message), 1) }
        },
      })
      return page
    }
    let page = makePage()
    const loadGate = deferred(), preferences = f.store.preferences
    f.store.preferences = async () => { await loadGate.promise; return f.prefs }
    const loading = page.loadSaved()
    assert.equal(page.formBusy(), true)
    callbacks[0].call(page, 'ignored while loading')
    assert.equal(page[url], '')
    await page.saveAndTest()
    assert.equal(f.writes(), 0)
    loadGate.resolve(); await loading; f.store.preferences = preferences
    assert.equal(page.hasSavedConfig, false)
    await page.saveAndTest()
    assert.equal(page.statusKey, urlError)
    assert.deepEqual(page.loadingMessages, [])
    assert.equal(calls, 0); assert.equal(f.writes(), 0)
    page[url] = 'https://fixture.invalid/service/'
    if (name === 'Komga') page.authKind = globals.KomgaAuthKind.BASIC
    if (basic) page.username = 'fixture'
    await page.saveAndTest()
    assert.equal(page.statusKey, basic ? 'server_error_missing_username_password' : 'server_error_missing_api_key')
    assert.equal(calls, 0); assert.equal(f.writes(), 0)
    if (basic) { page.username = 'fixture'; page.password = 'secret' } else page.apiKey = 'auth-key'
    const writeAsset = f.store.writeCredentialAsset
    f.store.writeCredentialAsset = async () => { throw new Error('raw asset error') }
    await page.saveAndTest()
    assert.equal(page.statusKey, 'server_status_save_failed')
    assert.equal(calls, 0); assert.equal(page.hasSavedConfig, false)
    f.store.writeCredentialAsset = writeAsset
    mode = 'failure'; await page.saveAndTest()
    assert.equal(page.statusKey, `${kind}_status_failed`)
    assert.equal(page.hasSavedConfig, true, `${kind}: persistence precedes network result`)
    if (name === 'Komga') {
      assert.deepEqual(page.statusArgs, ['server_error_libraries', 'server_hint_unknown'])
      mode = 'series-denied'
      await page.saveAndTest()
      assert.equal(page.statusKey, 'komga_status_failed', 'library access alone does not establish browse access')
      assert.deepEqual(page.statusArgs, ['komga_error_series', 'HTTP 403 · server_hint_forbidden'])
      const probe = [['GET', '/service/api/v1/libraries', null], ['POST', '/service/api/v1/series/list', '0']]
      assert.deepEqual(requests.splice(0), probe, 'permissions cannot trigger a second route')
      mode = 'login-page'
      await page.saveAndTest()
      assert.deepEqual(page.statusArgs, ['komga_error_series', 'server_hint_response'])
      assert.deepEqual(requests.splice(0), probe)
      mode = 'legacy'
      await page.saveAndTest()
      assert.equal(page.statusKey, 'komga_status_success')
      assert.deepEqual(requests.splice(0), [...probe, ['GET', '/service/api/v1/series', '0']])
    }
    mode = 'success'
    page = makePage(); await page.loadSaved()
    if (basic) {
      assert.equal(page.username, ''); assert.equal(page.password, '')
      assert.equal(page.hasSavedBasicCredential, true)
    }
    const beforeToken = [...f.secrets.values()][0]
    await page.saveAndTest()
    assert.equal(page.statusKey, `${kind}_status_success`)
    assert.equal([...f.secrets.values()][0], beforeToken, `${kind}: reopen and retest retains credential`)
    for (const callback of callbacks) {
      page.statusKey = 'old_result'; page.statusArgs = ['old']
      if (name === 'Opds') page.detectedVersion = 'old_version'
      callback.call(page, 'edited')
      assert.equal(page.statusKey, ''); assert.deepEqual(page.statusArgs, [])
      if (name === 'Opds') assert.equal(page.detectedVersion, '')
    }
    page = makePage(); await page.loadSaved()
    gate = deferred()
    const testing = page.saveAndTest()
    for (let tick = 0; tick < 30 && page.statusKey !== 'server_status_testing'; tick++) await Promise.resolve()
    assert.equal(page.formBusy(), true)
    assert.deepEqual(page.loadingMessages, ['server_status_testing'])
    const address = page[url], count = calls
    callbacks[0].call(page, 'ignored while testing')
    assert.equal(page[url], address)
    await page.clearServer(); await page.saveAndTest()
    assert.equal(page.hasSavedConfig, true); assert.equal(calls, count)
    gate.resolve(); gate = undefined; await testing
    assert.equal(page.statusKey, `${kind}_status_success`)
    assert.deepEqual(page.loadingMessages, [])
    if (name === 'Opds') assert.equal((await f.store.loadOpds()).server.version, globals.OpdsVersion.OPDS_2)
    if (basic) {
      const before = f.writes()
      page[url] = 'https://different.invalid/service'
      await page.saveAndTest()
      assert.equal(page.statusKey, 'server_error_reenter_credentials')
      assert.equal(f.writes(), before, `${kind}: do not transfer credential or overwrite on changed address`)
      page[url] = address
      f.secrets.clear()
      page = makePage(); await page.loadSaved()
      assert.equal(page.hasSavedConfig, true); assert.equal(page.hasSavedBasicCredential, false)
      assert.equal(page[url], address)
      callbacks[0].call(page, page[url])
      assert.equal(page.statusKey, 'server_error_reenter_credentials')
      await page.saveAndTest()
      assert.equal(page.statusKey, 'server_error_reenter_credentials')
      assert.equal(f.writes(), before, `${kind}: missing saved secret must not become anonymous`)
    } else {
      const before = f.writes(), callsBefore = calls
      f.secrets.clear()
      assert.equal(await f.store.loadKavita(), undefined)
      page = makePage(); await page.loadSaved()
      assert.equal(page.hasSavedConfig, true, 'Kavita metadata exists even if credential is unavailable')
      // #490 on 197: the old form lost a readable endpoint together with
      // the missing Auth Key. Only an unreadable record needs a generic error.
      assert.equal(page[url], address, 'losing the Auth Key must not hide the server address')
      assert.equal(page.apiKey, '')
      // 197 echoed the bound address into onChange after loading finished.
      callbacks[0].call(page, page[url])
      callbacks[1].call(page, '')
      assert.equal(page.statusKey, 'server_status_key_unavailable')
      assert.deepEqual(page.statusArgs, ['kavita_label_api_key'])
      await page.saveAndTest()
      assert.equal(f.writes(), before)
      assert.equal(calls, callsBefore)
      const original = f.metadata.get('kavita.server')
      f.metadata.set('kavita.server', '{')
      page = makePage(); await page.loadSaved()
      assert.equal(page.statusKey, 'server_status_load_failed')
      assert.equal(page[url], '')
      f.metadata.set('kavita.server', original)
      page = makePage(); await page.loadSaved()
      page.apiKey = 'replacement'
      await page.saveAndTest()
      assert.equal(page.statusKey, 'kavita_status_success')
      assert.equal((await f.store.loadKavita()).server.id, JSON.parse(original).id)
    }
    const del = f.prefs.delete
    f.prefs.delete = async () => { throw new Error('raw delete error') }
    await page.clearServer()
    assert.equal(page.statusKey, 'server_status_remove_failed'); assert.equal(page.hasSavedConfig, true)
    assert.deepEqual(page.loadingMessages, [])
    f.prefs.delete = del
    await page.clearServer()
    assert.equal(page.hasSavedConfig, false); assert.equal(page[url], '')
    assert.equal(await f.store.hasSavedConfiguration(kind), false)
  }
  for (const name of ['Komga', 'WebDav', 'Opds']) {
    const f = fixture(), method = `save${name}`, urlKey = name === 'Opds' ? 'rootUrl' : 'baseUrl'
    const draft = { [urlKey]: 'https://fixture.invalid', username: 'one', password: 'secret', authKind: globals.KomgaAuthKind.BASIC }
    await f.store[method](draft)
    const replaced = await f.store[method]({ ...draft, username: 'two', preserveSavedCredentials: true })
    assert.equal(replaced.credential.basicToken, Buffer.from('two:secret').toString('base64'))
    const empty = { ...draft, username: '', password: '' }
    if (name === 'Komga') {
      await assert.rejects(f.store[method](empty), error => error.resourceKey === 'server_error_missing_username_password')
      await f.store.saveKomga({ ...draft, authKind: globals.KomgaAuthKind.NONE })
      await assert.rejects(f.store.saveKomga({ ...empty, preserveSavedCredentials: true }),
        error => error.resourceKey === 'server_error_missing_username_password')
    } else {
      const anonymous = await f.store[method](empty)
      assert.equal(anonymous.credential, undefined, `${name}: unspecified preserve flag retains existing API semantics`)
    }
  }
  console.log('PASS: actual store/page methods in isolated host fixtures — four-protocol load/edit/missing/save/network/remove states and Basic credential preservation; no device or real account acceptance')
}
run().catch(error => { console.error(error); process.exitCode = 1 })
