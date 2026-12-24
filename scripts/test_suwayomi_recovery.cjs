const assert = require('node:assert/strict')
const test = require('node:test')
const { globals, evaluate, read, withoutImports, serverRuntime } = require('./remote_server_fixture.cjs')

test('Suwayomi negotiates HTTP/1.1 before login and never repeats an ambiguous write', async () => {
  const baseUrl = 'https://library.example.org/sub'
  const calls = []
  const { HarmonyHttpAdapter } = serverRuntime({ http: {
    RequestMethod: { POST: 'POST', GET: 'GET' }, HttpDataType: { STRING: 'string' }, HttpProtocol: { HTTP1_1: 0 },
    createHttp: () => ({ destroy() {}, async request(url, options) {
      const op = options.extraData && JSON.parse(options.extraData).query.match(/result:(\w+)/)[1]
      calls.push([url, op, options.usingProtocol, options.header.Authorization, options.maxRedirects])
      if (op && (options.usingProtocol !== 0 || op === 'createCategory')) {
        throw Object.assign(Error('HTTP2 framing layer'), { code: 2300016 })
      }
      const result = op === 'login' ? { accessToken: 'access', refreshToken: 'refresh' } : { nodes: [] }
      return { responseCode: 200, result: JSON.stringify({ data: { result } }), header: {} }
    } }),
  } })
  const account = { server: { id: 'test', baseUrl, authKind: 'login' }, credential: { username: 'test', password: 'fixture' } }
  const client = new globals.SuwayomiClient(account, new HarmonyHttpAdapter('Suwayomi'))
  assert.deepEqual(await client.categories(), [])
  await assert.rejects(client.editCategory('one'), e =>
    globals.privateLibraryFailureMessage(e, 'Suwayomi') === 'server_hint_http2 (2300016)')
  await new HarmonyHttpAdapter('Komga').request({ method: 'GET', url: baseUrl, headers: {} })
  const api = baseUrl + '/api/graphql'
  assert.deepEqual(calls, [
    [api, 'login', 0, undefined, 0],
    [api, 'categories', 0, 'Bearer access', 0],
    [api, 'createCategory', 0, 'Bearer access', 0],
    [baseUrl, undefined, undefined, undefined, undefined],
  ])
})

test('UI_LOGIN observes a short JWT lifetime and shares a refresh across image and GraphQL requests', async () => {
  const now = 1800000000000
  let time = now
  const { jwtExpiryMs, PrivateLibraryRequestError, validSuwayomiUrl } = globals
  const { SuwayomiClient } = evaluate(withoutImports(read('remote/SuwayomiClient.ets')),
    { jwtExpiryMs, PrivateLibraryRequestError, validSuwayomiUrl, Date: { now: () => time } })
  const jwt = exp => 'fixture.' + Buffer.from(JSON.stringify({ exp })).toString('base64url') + '.test'
  const calls = []
  let refreshReply
  const client = new SuwayomiClient({ server: { id: 's', baseUrl: 'https://fixture.invalid', authKind: 'login' },
    credential: { username: 'test', password: 'fixture' } }, { async request({ body, headers }) {
    const { query, variables } = JSON.parse(body)
    const op = query.match(/result:(\w+)/)[1]
    calls.push(op)
    if (op === 'refreshToken') {
      assert.equal(variables.token, 'refresh')
      if (refreshReply) return refreshReply
    }
    if (op === 'categories') assert.equal(headers.authorization, 'Bearer ' + jwt(time / 1000 + 16))
    const result = op === 'categories' ? { nodes: [] } : { accessToken: jwt(time / 1000 + 16),
      refreshToken: op === 'login' ? 'refresh' : undefined }
    return { status: 200, body: JSON.stringify({ data: { result } }) }
  } })
  const first = await client.imageHeaders()
  time += 17000
  const [renewed, , concurrent] = await Promise.all([client.imageHeaders(), client.categories(), client.imageHeaders()])
  assert.notEqual(renewed.authorization, first.authorization)
  assert.equal(renewed.authorization, concurrent.authorization)
  assert.deepEqual(calls, ['login', 'refreshToken', 'categories'])
  time += 17000
  const failure = message => ({ status: 200, body: JSON.stringify({ data: { result: null },
    errors: [{ path: ['result'], message: 'Exception while fetching data (/result) : ' + message }] }) })
  for (const [reply, expected] of [
    [{ status: 503, body: '' }, { kind: 'http', code: 503 }],
    [{ status: 403, body: '' }, { kind: 'http', code: 403 }],
    [failure('Database unavailable'), { kind: 'server_operation' }],
    [{ status: 200, body: '{"data":{"result":{}}}' }, { kind: 'response' }],
  ]) {
    refreshReply = reply
    const start = calls.length
    await assert.rejects(client.imageHeaders(), expected)
    assert.deepEqual(calls.slice(start), ['refreshToken'])
  }
  refreshReply = failure('The Token has expired.\r\n\r\ncom.auth0.jwt.exceptions.TokenExpiredException: The Token has expired.')
  await client.categories()
  assert.deepEqual(calls.slice(-3), ['refreshToken', 'login', 'categories'])
})

test('concurrent Suwayomi image 401s renew the original session once and stop on a second 401', async () => {
  const baseUrl = 'https://fixture.invalid'
  const { fetchSuwayomiImage } = evaluate(withoutImports(read('model/CoverImageCacheService.ets')), globals)
  const ops = []
  const client = new globals.SuwayomiClient({ server: { id: 's', baseUrl, authKind: 'login' }, credential: {} },
    { async request({ body }) {
      ops.push(JSON.parse(body).query.match(/result:(\w+)/)[1])
      const result = { accessToken: 'token' + ops.length, refreshToken: 'refresh' }
      return { status: 200, body: JSON.stringify({ data: { result } }) }
    } })
  await assert.rejects(fetchSuwayomiImage(client, baseUrl + '.elsewhere/api/v1/manga/1/thumbnail',
    async () => assert.fail('unexpected request')), /suwayomi_invalid/)
  assert.equal(ops.length, 0)
  const image = async kind => fetchSuwayomiImage(client, baseUrl + '/api/v1/manga/1/' +
    (kind === 'cover' ? 'thumbnail' : 'chapter/1/page/0'), async headers => {
    if (headers.Authorization === 'Bearer token1') throw Error(kind + '_image_http_401')
    return headers.Authorization
  })
  assert.deepEqual(await Promise.all([image('cover'), image('reader_remote')]), ['Bearer token2', 'Bearer token2'])
  assert.deepEqual(ops, ['login', 'refreshToken'])
  const url = baseUrl + '/api/v1/manga/1/thumbnail'
  await assert.rejects(fetchSuwayomiImage(client, url, async () => { throw Error('cover_image_http_403') }), /http_403/)
  assert.equal((await client.imageHeaders('Bearer token1')).authorization, 'Bearer token2')
  const fail = async () => { throw Error('cover_image_http_401') }
  await assert.rejects(fetchSuwayomiImage(client, url, fail), /http_401/)
  await assert.rejects(fetchSuwayomiImage(client, url, async () => { client.close(); return fail() }), { kind: 'credentials' })
  assert.deepEqual(ops, ['login', 'refreshToken', 'refreshToken'])
})

test('only the current Suwayomi detail may offer a public link and a receipt cannot clear it', async () => {
  const baseUrl = 'https://books.example.org:8443'
  const page = 'https://comics.example.org/work?id=8'
  const { syncReadingWorkAddress } = evaluate(withoutImports(read('deviceSync/DeviceSyncData.ets')), globals)
  const record = { server: { id: 'remote', baseUrl, authKind: 'none' } }
  const row = { id: 8, sourceId: '120', source: { id: '120' }, title: 'Example', inLibrary: false,
    genre: ['国漫', '', '热血', ' '], chapters: { totalCount: 1 }, categories: { nodes: [] } }
  const chapter = { id: 9, mangaId: 8, name: 'One', sourceOrder: 1, pageCount: 4, lastPageRead: 0,
    lastReadAt: '0', isRead: false, isBookmarked: false, isDownloaded: false }
  let link = page
  let rejectField = false
  let resolverFailure = false
  let fetches = 0
  const transport = { async request({ body }) {
    const { query } = JSON.parse(body)
    const fetch = query.includes('fetchMangaAndChapters')
    if (fetch) fetches++
    const result = { ...row }
    if (query.includes('realUrl')) {
      if (rejectField) return { status: 200, body: JSON.stringify({
        data: null,
        errors: [{ message: "Validation error (FieldUndefined@[manga/realUrl]) : Field 'realUrl' in type 'MangaType' is undefined" }]
      }) }
      if (resolverFailure) return { status: 200, body: JSON.stringify({
        data: { result: null, catalogue: { nodes: [] } },
        errors: [{ message: 'unavailable', path: fetch ? ['result', 'manga', 'realUrl'] : ['result', 'realUrl'] }]
      }) }
      result.realUrl = link
    }
    const data = fetch ? { result: { manga: result, chapters: [chapter] } } :
      { result, catalogue: { nodes: [chapter] } }
    return { status: 200, body: JSON.stringify({ data }) }
  } }
  let session = new globals.SuwayomiClient(record, transport)
  class RemoteServerStore { static currentSuwayomiSession() { return session } }
  const models = evaluate(withoutImports(read('model/ComicModels.ets')), globals)
  const server = evaluate(withoutImports(read('remote/SuwayomiModels.ets')), { ...globals, ...models })
  const { SuwayomiWork } = evaluate(withoutImports(read('model/SuwayomiWork.ets')).replace(/@ObservedV2|@Trace /g, ''),
    { ...globals, ...server, syncReadingWorkAddress, RemoteServerStore, url: { URL: { parseURL: v => new URL(v) } } })
  const work = new SuwayomiWork({}, 'remote', server.suwayomiComicId('remote', 8))
  await session.details(8, false)
  const comic = work.preview()
  assert.deepEqual(Array.from(comic.sourceMetadata.tags), ['国漫', '热血'])
  assert.equal(work.webUrl, page)
  assert.equal(comic.sourceMetadata.webUrl, undefined)
  work.manga = await session.manga(8)
  assert.equal(work.webUrl, page)
  for (const bad of [baseUrl + '/manga/8', 'http://books.example.org./x', 'https://lan.local/p', 'http://127.0.0.1/p',
    page + '&code=abc&state=return', page + '&%254ASeSSionID=abc', 'https://comics.example.org/web;jsessionid=value',
    'https://user:password@comics.example.org/p', page + '&%2574oken=abc', '/manga/8', 'file:///manga', null]) {
    assert.equal(work.publicPage(bad), undefined)
  }
  row.inLibrary = true
  link = null
  await session.details(8, true)
  work.preview()
  assert.equal(work.webUrl, undefined)
  link = page
  await session.details(8, true)
  work.preview()
  assert.equal(work.webUrl, page)
  const before = fetches
  resolverFailure = true
  assert.equal((await session.details(8, false)).chapters[0].id, 9)
  assert.equal((await session.details(8, true)).chapters[0].id, 9)
  assert.equal(fetches, before + 1)
  resolverFailure = false
  await session.details(8, false)
  work.preview()
  assert.equal(work.webUrl, page)
  session = new globals.SuwayomiClient(record, transport)
  assert.equal(work.webUrl, undefined)
  rejectField = true
  assert.equal((await session.details(8, false)).chapters.length, 1)
  work.preview()
  assert.equal(work.webUrl, undefined)
})

test('Suwayomi distinguishes a missing extension from a rejected session without replaying a source failure', async () => {
  // 2.4.2373 returns stored data plus a pathless error for a detail refresh.
  // Its page resolver instead wraps the same exception in a GraphQL error.
  const missing = 'Source not installed: 792932060924485302'
  const rejected = 'Exception while fetching data (/result) : Unauthorized\r\n\r\n'
  const guest = rejected + 'suwayomi.tachidesk.server.user.UnauthorizedException: Unauthorized\n\tat requireUser'
  const upstream = rejected + 'java.lang.Exception: Unauthorized'
  let reply
  const calls = []
  const client = new globals.SuwayomiClient(
    { server: { id: 'suwayomi-test', baseUrl: 'http://127.0.0.1', authKind: 'login' }, credential: {} },
    { async request({ body }) {
      const op = JSON.parse(body).query.match(/result:(\w+)/)[1]
      calls.push(op)
      return { status: 200, body: JSON.stringify(op === 'login' ? { data: { result: { accessToken: 'session' } } } : reply) }
    } })
  reply = { data: { result: { manga: {}, chapters: [] } }, errors: [{ message: missing }] }
  await assert.rejects(client.details(5, true), { kind: 'source_missing' })
  assert.equal(client.detailsPreview(5), undefined)
  // A real uninstall in r2373 takes the nullable-source branch during
  // refresh. Its pathless error can accompany an out-of-date library row.
  reply = { data: { result: { manga: {}, chapters: [] } }, errors: [{ message: 'Missing source 101' }] }
  await assert.rejects(client.details(5, true), { kind: 'source_unavailable' })
  const root = message => ({ path: ['result'], message })
  const wrapped = 'Exception while fetching data (/result) : ' + missing +
    '\r\n\r\nsuwayomi.tachidesk.manga.impl.util.source.StubSource$SourceNotInstalledException: ' + missing
  reply = { data: null, errors: [root(wrapped)] }
  await assert.rejects(client.pages(7, 5), { kind: 'source_missing' })
  for (const errors of [[root(upstream)], [root(guest), root(upstream)], [root('Login required by source')]]) {
    reply = { data: null, errors }
    const before = calls.length
    await assert.rejects(client.pages(7, 5), e => e.kind !== 'credentials' && e.kind !== 'source_missing')
    assert.deepEqual(calls.slice(before), ['fetchChapterPages'])
  }
  reply = { data: null, errors: [root(guest)] }
  const before = calls.length
  await assert.rejects(client.pages(7, 5), { kind: 'credentials' })
  assert.deepEqual(calls.slice(before), ['fetchChapterPages', 'login', 'fetchChapterPages'])
})

test('an unavailable source still reconciles Web removal and chapter edits from a complete saved catalogue', async () => {
  const manga = { id: 5, title: 'Saved', inLibrary: true, categories: { nodes: [] }, source: null,
    sourceId: '101', chapters: { totalCount: 1 } }
  const chapter = { id: 7, mangaId: 5, name: 'One', sourceOrder: 1, pageCount: 11, lastPageRead: 2,
    lastReadAt: '1234', isRead: true, isBookmarked: true, isDownloaded: false }
  const stale = { manga, chapters: [chapter] }
  const saved = { result: { ...manga, inLibrary: false },
    catalogue: { nodes: [{ ...chapter, isRead: false, isBookmarked: false }] } }
  const calls = []
  const client = new globals.SuwayomiClient(
    { server: { id: 'suwayomi-test', baseUrl: 'http://127.0.0.1', authKind: 'none' } },
    { async request({ body }) {
      const op = JSON.parse(body).query.match(/result:(\w+)/)[1]
      calls.push(op)
      const response = op === 'manga' ? { data: saved } :
        { data: { result: stale }, errors: [{ message: 'Missing source 101' }] }
      return { status: 200, body: JSON.stringify(response) }
    } })
  const failures = []
  const reload = () => client.details(5, true, true, error => failures.push(error.kind))
  const fresh = await reload()
  assert.deepEqual(calls, ['fetchMangaAndChapters', 'manga'])
  assert.deepEqual(failures, ['source_unavailable'])
  assert.equal(fresh.manga.inLibrary, false)
  assert.deepEqual(fresh.chapters, saved.catalogue.nodes)
  saved.catalogue.nodes = []
  await assert.rejects(reload(), { kind: 'response' })
  assert.equal(client.detailsPreview(5), fresh)
})

test('a retained phone download keeps its original reader identity without joining another catalogue', () => {
  const comicId = globals.suwayomiComicId('suwayomi-a', 23)
  const chapterId = globals.suwayomiChapterId('suwayomi-a', 17)
  const row = { comicId, chapterId, comicTitle: 'island', chapterTitle: 'next', pageCount: 4, updatedAt: 101 }
  const other = globals.suwayomiChapterId('suwayomi-b', 17)
  const restored = globals.suwayomiDownloadedComic(comicId, [row, { ...row, chapterId: other }])
  assert.equal(restored.remoteServerId, 'suwayomi-a')
  assert.equal(restored.remoteResourceId, '23')
  assert.deepEqual(Array.from(restored.chapters, chapter => chapter.id), [chapterId])
  assert.equal(globals.suwayomiDownloadIdentity(comicId, other), undefined)
  assert.equal(globals.suwayomiDownloadIdentity(comicId, chapterId + 'x'), undefined)
  assert.equal(globals.suwayomiDownloadIdentity(comicId, chapterId + '0'.repeat(20)), undefined)
})

test('refreshing a paged selection retains deep chapters by identity and rechecks pending edits and downloads', async () => {
  const presentation = evaluate(withoutImports(read('model/LibraryUpdatePresentation.ets')), globals)
  const { collectUpdateSelection, actionableUpdates } =
    evaluate(withoutImports(read('model/SuwayomiUpdateSelection.ets')), { ...globals, ...presentation })
  const data = Array.from({ length: 513 }, (_, n) => ({
    mangaId: n % 4 + 1, manga: {sourceId: '33'}, id: 900 - n, fetchedAt: '1001', isRead: n === 0, isDownloaded: n === 1 }))
  const client = {
    serverId: 'suwayomi-test',
    async releaseKeys(offset, unread, ids) {
      const all = data.filter(row => (!unread || !row.isRead) && (!ids || ids.includes(row.id)))
      return { totalCount: all.length, nodes: all.slice(offset, offset + 500),
        pageInfo: { hasNextPage: offset + 500 < all.length } }
    },
  }
  let cancelled = false
  assert.equal(await collectUpdateSelection(client, false, () => !cancelled, () => { cancelled = true }), undefined)
  const collect = selected => collectUpdateSelection(client, false, () => true, () => {}, selected)
  const all = await collect()
  assert.equal(all.size, data.length)
  const old = [...all.keys()]
  const selection = new Map([old[0], old[1], old[2], old.at(-1)].map(key => [key, all.get(key)]))
  data.splice(2, 1)
  data.unshift({ ...data[1], id: 999 })
  const checked = await collect(selection)
  const [first, second, last] = checked.values()
  assert.deepEqual([...checked.keys()], [old[0], old[1], old.at(-1)])
  assert.deepEqual(actionableUpdates([...checked.values()], new Map([[first.chapterId, false]])), [first, second, last])
  assert.deepEqual(actionableUpdates([...checked.values()], new Map(), new Set([last.chapterId])), [first])
  assert.equal((await collect(all)).size, 512)
})

test('a local DNS reply must match the question, link and responding host, and never replay a timed out POST', async () => {
  const packet = Uint8Array.from(Buffer.from('65998400000100010000000003617478056c6f63616c000001000103415458c010000100010000000a0004c0a83205', 'hex'))
  const answer = (bytes = packet, sender = '192.168.50.5', link = '192.168.50.10') =>
    globals.localNameAnswer(bytes.buffer, 'atx.local', 0x6599, sender, 5353, link, 24)
  assert.deepEqual(answer(), { address: '192.168.50.5', lifetime: 10000 })
  assert.equal(answer(packet.slice(0, -1)), undefined)
  assert.equal(answer(packet, '192.168.50.6'), undefined)
  assert.equal(answer(packet, '192.168.50.5', '192.168.49.10'), undefined)
  for (const index of [0, 13, 28, 32]) {
    const corrupt = packet.slice()
    corrupt[index] ^= 1
    assert.equal(answer(corrupt), undefined)
  }
  assert.deepEqual(new Uint8Array(globals.localNameQuestion('atx.local', 0x6599)), packet.slice(0, 27).map(
    (v, i) => [2, 7].includes(i) ? 0 : v))
  let count = 0
  await assert.rejects(globals.withLocalNameFallback('https://atx.local:4567/api/graphql', async () => {
    count++
    throw Object.assign(Error('timeout'), { code: 2300028 })
  }, async () => { count++ }), /timeout/)
  assert.equal(count, 1)
})

test('a Web change can match a draft without submitting it, but must not revive a confirmed batch edit', () => {
  const picker = withoutImports(read('components/LibraryCategoryPicker.ets')).split('@ComponentV2')[0]
  const { CategoryPickerDraft } = evaluate(picker, globals)
  const draft = new CategoryPickerDraft()
  const choices = first => [{ id: 'a', initial: first }, { id: 'b', initial: 'none' }]
  // Web added A while the editor was in category management. The user now
  // adds B, and Web removes A again just before the user confirms both.
  draft.save(new Map([['a', 'all']]))
  draft.membershipsConfirmed()
  const edits = draft.restore(choices('all'))
  edits.set('b', 'all')
  draft.save(edits)
  const submitted = draft.restore(choices('none'))
  assert.deepEqual([...submitted], [['a', 'all'], ['b', 'all']])
  draft.submitting(submitted, choices('none'))
  // Only A succeeded. A subsequent Web removal must survive retrying B.
  draft.membershipsConfirmed()
  assert.deepEqual([...draft.restore(choices('all'))], [['b', 'all']])
  assert.deepEqual([...draft.restore(choices('mixed'))], [['b', 'all']])
})

test('a lost category reply is checked against the selected book without replaying or dropping other memberships', async () => {
  let ids = [2, 7]
  const calls = []
  const client = new globals.SuwayomiClient({ server: { id: 'suwayomi-test', baseUrl: 'http://127.0.0.1', authKind: 'none' } },
    { async request({ body }) {
      const { query, variables } = JSON.parse(body)
      assert.equal(variables.id, 5)
      if (query.includes('result:updateMangaCategories(')) {
        calls.push(variables.patch)
        return { status: 503, body: '' }
      }
      assert.ok(query.includes('result:manga('))
      calls.push('read')
      const result = { id: 5, title: 'Sample', inLibrary: true, categories: { nodes: ids.map(id => ({ id })) } }
      return { status: 200, body: JSON.stringify({ data: { result } }) }
    } })
  const changes = []
  client.onMembership = manga => changes.push(manga.categories.nodes.map(row => row.id))
  const patch = { addToCategories: [2], removeFromCategories: [1] }
  await client.setCategories(5, [2], [1])
  assert.deepEqual(changes, [[2, 7]])
  ids = [1, 2, 7] // Addition alone does not confirm the requested removal.
  await assert.rejects(client.setCategories(5, [2], [1]))
  // The save failed, but the independent read is still authoritative.
  assert.deepEqual(changes.at(-1), [1, 2, 7])
  assert.deepEqual(calls, [patch, 'read', patch, 'read'])
})

test('extension retries require the confirmed origin and a real installed version change', async () => {
  const { applyServerPackages, pendingServerPackages } = evaluate(withoutImports(read('model/SuwayomiExtensions.ets')), globals)
  const offer = { pkgName: 'sample', isInstalled: true, isObsolete: false, hasUpdate: true,
    storeIndexUrl: 'https://store.example/repo.json', versionName: 'v3', versionCodeLong: '9007199254740992' }
  let current = offer
  let calls = 0
  const client = { extension: async () => current, extensions: async () => [current],
    async changeExtension() {
      calls++
      current = { ...offer, hasUpdate: false, isObsolete: true }
      throw Error('lost')
    } }
  const apply = () => applyServerPackages(client, [offer], 'update', () => true, () => {})
  assert.deepEqual((await apply()).failed, [offer])
  // Suwayomi 2.4.2373 keeps hasUpdate set if a pending release is withdrawn.
  current = { ...offer, isObsolete: true }
  assert.deepEqual((await applyServerPackages(client, [current], 'update', () => true, () => {})).failed, [current])
  assert.equal(calls, 1)
  current = { ...offer, storeIndexUrl: 'https://changed.example/index.pb' }
  assert.deepEqual((await apply()).failed, [offer])
  current = { ...offer, hasUpdate: false, versionCodeLong: '9007199254740993' }
  assert.equal((await apply()).skipped, 1)
  // A different client finished while our preflight was unreachable.
  // Reading the final version must not count a write we never made.
  client.extension = async () => { throw Error('offline') }
  const elsewhere = await apply()
  assert.deepEqual(elsewhere.failed, [])
  assert.equal(elsewhere.skipped, 1)
  client.extensions = async () => { throw Error('cannot list') }
  await assert.rejects(apply(), /cannot list/)
  assert.equal(pendingServerPackages(client), undefined)
  assert.equal(calls, 1)
})

test('a missing source uses the full 64-bit catalogue identity, then rechecks the work before installing', async () => {
  const proto = evaluate(withoutImports(read('model/MihonProtoReader.ets')), { buffer: Buffer })
  const { decodeExtensionIndex } = evaluate(withoutImports(read('remote/SuwayomiExtensionIndex.ets')), {
    ...proto, buffer: Buffer,
    inflateBackupGzip: async input => Uint8Array.from(require('node:zlib').gunzipSync(Buffer.from(input))).buffer
  })
  // Embedded ExtensionList, one package with two consecutive Long ids.
  const binary = Buffer.from('aa062a0a28120a73616d706c652e706b67289bbc06420a08b6bdb0f3a1f0c3800b420a08b7bdb0f3a1f0c3800b', 'hex')
  const rows = await decodeExtensionIndex(Uint8Array.from(require('node:zlib').gzipSync(binary)).buffer, false)
  const id = '792932060924485302'
  assert.deepEqual(rows, [{ pkg: 'sample.pkg', code: '106011', sources: [id, '792932060924485303'] }])
  const actions = evaluate(withoutImports(read('model/SuwayomiExtensions.ets')), globals)
  let liveRows = rows
  const { SuwayomiSourceInstall, matchSuwayomiExtension, unavailableSuwayomiSource } =
    evaluate(withoutImports(read('model/SuwayomiSourceInstall.ets')), { ...globals, ...actions,
      extensionListAddress: s => s.indexUrl, readExtensionIndex: async () => liveRows })
  const store = { indexUrl: 'https://store.example/index.pb' }
  const item = { pkgName: 'sample.pkg', storeIndexUrl: store.indexUrl, versionCodeLong: '106011',
    isInstalled: false, isObsolete: false }
  const stores = [{ store, entries: rows }]
  assert.equal(unavailableSuwayomiSource({ sourceId: id }), '')
  assert.equal(matchSuwayomiExtension('792932060924485304', stores, [item]), undefined)
  assert.equal(matchSuwayomiExtension(id, stores, [{ ...item, versionCodeLong: '106010' }]), undefined)
  assert.equal(matchSuwayomiExtension(id, stores.concat({ store: { indexUrl: 'https://other.example/index.pb' },
    entries: rows }), [item]), undefined)
  let sourceId = id
  let reads = 0
  const writes = []
  const client = {
    knownExtensions: [{ ...item, isInstalled: true }], // Web uninstalled it after the manager loaded.
    async extensionIndices() { if (++reads === 1) throw Error('offline'); return [store] },
    async extensions(refresh, verifyOnly) {
      assert.deepEqual([refresh, verifyOnly], [false, true])
      return writes.length ? [{ ...item, isInstalled: true }] : [item]
    },
    async manga() { return { sourceId, source: writes.length ? { id } : null } },
    async extension() { return item },
    async changeExtension(...args) { writes.push(args) }
  }
  const repair = new SuwayomiSourceInstall(client, 5, id)
  const warming = repair.prepare()
  assert.equal(repair.prepare(), warming, 'join a pending lookup')
  assert.equal(await warming, undefined)
  const offer = await repair.prepare()
  assert.equal(reads, 2, 'reading on the same detail can recover a failed preflight')
  assert.equal(offer.item, item)
  const changed = new SuwayomiSourceInstall({ ...client }, 5, id)
  liveRows = []
  assert.equal(await changed.prepare(), undefined)
  liveRows = rows
  assert.equal((await changed.prepare()).item, item, 'a previously empty index can be populated by Web')
  assert.equal(await repair.install(offer, undefined, () => false), 'cancelled')
  sourceId = '792932060924485303'
  assert.equal(await repair.install(offer, undefined, () => true), 'manage')
  assert.deepEqual(writes, [])
  sourceId = id
  liveRows = rows.concat({ ...rows[0], pkg: 'another.pkg' })
  assert.equal(await repair.install(offer, undefined, () => true), 'manage')
  assert.deepEqual(writes, [])
  liveRows = rows
  assert.equal(await repair.install(offer, undefined, () => true), 'ready')
  assert.equal(await repair.install(offer, undefined, () => true), 'ready')
  assert.deepEqual(writes, [['sample.pkg', 'install']])
})

test('a lost install receipt is checked before asking the user for a second installation', async () => {
  const item = { name: 'Sample', pkgName: 'sample.pkg', storeIndexUrl: 'https://example.org/index.pb',
    versionName: '1.1', versionCodeLong: '11', isInstalled: false, isObsolete: false }
  const actions = evaluate(withoutImports(read('model/SuwayomiExtensions.ets')), globals)
  const { SuwayomiSourceInstall } = evaluate(withoutImports(read('model/SuwayomiSourceInstall.ets')),
    { ...globals, ...actions, extensionListAddress: store => store.indexUrl,
      readExtensionIndex: async () => [{ sources: ['123'], pkg: item.pkgName, code: '11' }] })
  let installed = false, writes = 0, prompts = 0, lost = true
  const client = {
    async manga() { return { sourceId: '123', source: installed ? { id: '123' } : null } },
    async extensionIndices() { return [{ indexUrl: item.storeIndexUrl }] },
    async extension() { return item },
    async changeExtension() { installed = ++writes > 1 },
    async extensions() {
      if (writes && lost) throw Error('readback lost')
      return [{ ...item, isInstalled: installed }]
    },
  }
  const { requestSuwayomiInstall } = evaluate(withoutImports(read('components/SuwayomiExtensionAction.ets')),
    { ...globals, ...actions, RemoteServerStore: { currentSuwayomiSession: () => client },
      serverFilters: () => ({ canOpenCatalog: () => true }), AppStrings: { get: k => k, effectiveLocale: () => 'en' },
      komaAlertOptions: value => value, ThemeConstants: {}, komaShowToast() {}, komaToastOptions: value => value })
  const ui = { showAlertDialog(options) {
    prompts++
    assert.equal(actions.pendingServerPackages(client), undefined)
    options.secondaryButton.action()
  } }
  const repair = new SuwayomiSourceInstall(client, 5, '123')
  const ask = () => requestSuwayomiInstall(ui, repair, () => true, () => {})
  assert.equal(await ask(), 'failed')
  assert.ok(actions.pendingServerPackages(client))
  assert.equal(await ask(), 'failed')
  assert.deepEqual([prompts, writes], [1, 1])
  lost = false
  assert.equal(await ask(), 'ready')
  assert.deepEqual([prompts, writes], [2, 2])
})

test('a stale chapter badge, missing chapter and a lost reply cannot cause a duplicate enqueue or cancellation', async () => {
  const chapters = [1, 2, 3].map(id => ({ id, mangaId: 10, name: 'C' + id, pageCount: 4, lastPageRead: 0,
    lastReadAt: '0', sourceOrder: id, isDownloaded: id === 1, isRead: false, isBookmarked: false }))
  const order = [2, 9]
  let sourceId = '33'
  let installed = true
  const queue = () => ({ state: 'STOPPED', queue: order.map((id, position) => ({
    position, progress: 0, state: 'QUEUED', chapter: { id, name: 'C' + id },
    manga: { id: id === 9 ? 12 : 10, title: 'sample' },
  })) })
  const writes = []
  const client = new globals.SuwayomiClient({ server: { id: 'suwayomi-test', baseUrl: 'http://127.0.0.1', authKind: 'none' } },
    { async request({ body }) {
      const { query, variables } = JSON.parse(body)
      const reply = result => ({ status: 200, body: JSON.stringify({ data: { result } }) })
      if (query.includes('result:chapters(')) {
        // The server resolves the chapter projection and optional downloadStatus
        // in a single GraphQL response, including when a mutation reply was lost.
        const result = { nodes: chapters.filter(c => variables.ids.includes(c.id)) }
        const status = query.includes('status:downloadStatus') ? queue() : undefined
        const owner = { id: variables.id, sourceId, source: installed ? { id: sourceId } : null }
        return { status: 200, body: JSON.stringify({ data: { result, status, owner } }) }
      }
      if (query.includes('result:downloadStatus')) return reply(queue())
      if (query.includes('result:deleteDownloadedChapter')) {
        writes.push(variables.id)
        chapters.find(row => row.id === variables.id).isDownloaded = false
        throw Error('lost delete response')
      }
      writes.push(variables.input)
      if (query.includes('result:enqueueChapterDownloads')) order.push(...variables.input.ids)
      else if (query.includes('result:dequeueChapterDownloads')) {
        order.push(11) // Another client adds a chapter between the check and the mutation.
        for (const id of variables.input.ids) order.splice(order.indexOf(id), 1)
      } else if (query.includes('result:dequeueChapterDownload')) order.splice(order.indexOf(variables.input.id), 1)
      else if (query.includes('result:clearDownloader')) {
        order.push(11)
        order.length = 0
      }
      throw Error('lost response')
    } })
  await assert.rejects(client.enqueueMissing(10, [1, 42], () => true))
  assert.deepEqual(await client.missingDownloads(10, [3, 2, 1, 3], () => true), [3])
  // The detail screen can retain a phone-only chapter (42) after delisting.
  const mixed = await client.missingDownloads(10, [42, 3, 2, 1], () => true, true)
  assert.deepEqual(mixed, [3])
  // A local source can report isDownloaded=false even though Suwayomi
  // skips it. Recheck the owning source just before trying to enqueue.
  sourceId = '0'
  assert.equal(await client.enqueueMissing(10, [3], () => true), 0)
  sourceId = '33'
  assert.deepEqual(writes, [])
  assert.equal(await client.enqueueMissing(10, [3, 2, 1, 3], () => true), 1)
  assert.equal(await client.enqueueMissing(10, [3, 2, 1], () => true), 0)
  await client.changeQueue('reorderChapterDownload', () => false, 9)
  await assert.rejects(client.changeQueue('clearDownloader', () => true, undefined, false, new Set([2, 9])))
  assert.deepEqual((await client.changeQueue('dequeueChapterDownload', () => true, 2)).queue.map(c => c.chapter.id), [9, 3])
  await client.changeQueue('dequeueChapterDownload', () => true, 2)
  assert.deepEqual(writes, [{ ids: [3] }, { id: 2 }])
  await client.changeQueue('clearDownloader', () => true, undefined, false, new Set([9, 3]))
  assert.deepEqual(order, [11])
  assert.deepEqual(writes.at(-1), { ids: [9, 3] })
  // r2373 can acknowledge a delete against a missing extension's stub
  // folder without touching the real files. Never send that mutation.
  const before = writes.length
  installed = false
  await assert.rejects(client.deleteDownload(10, 1, () => true), { kind: 'source_unavailable' })
  await assert.rejects(client.enqueueMissing(10, [3], () => true), { kind: 'source_unavailable' })
  assert.equal(writes.length, before)
  installed = true
  assert.equal(await client.deleteDownload(10, 1, () => true), true)
  assert.equal(await client.deleteDownload(10, 1, () => true), false)
  assert.deepEqual(writes.slice(before), [1])
})

test('a group write covers only its own work and never replays a lost reply', async () => {
  const chapters = [2, 3, 9].map(id => ({ id, mangaId: id === 9 ? 12 : 10, name: 'C' + id, pageCount: 4,
    lastPageRead: 0, lastReadAt: '0', sourceOrder: id, isDownloaded: false, isRead: false, isBookmarked: false }))
  const order = [2, 9, 3, 5]
  const states = new Map([[2, 'ERROR'], [3, 'ERROR'], [5, 'QUEUED'], [9, 'QUEUED']])
  let lost = false
  const writes = []
  const queue = () => ({ state: 'STARTED', queue: order.map((id, position) => ({ position, progress: 0, tries: 1,
    state: states.get(id), chapter: { id, name: 'C' + id },
    manga: { id: id === 9 ? 12 : 10, title: id === 9 ? 'other' : 'sample' } })) })
  const client = new globals.SuwayomiClient({ server: { id: 'suwayomi-test', baseUrl: 'http://127.0.0.1', authKind: 'none' } },
    { async request({ body }) {
      const { query, variables } = JSON.parse(body)
      const reply = result => ({ status: 200, body: JSON.stringify({ data: { result } }) })
      if (query.includes('result:chapters(')) return reply({ nodes: chapters.filter(c => variables.ids.includes(c.id)) })
      if (query.includes('result:downloadStatus')) return reply(queue())
      writes.push(variables.input)
      if (lost) throw Error('lost response')
      if (query.includes('result:enqueueChapterDownloads')) {
        // The retried tasks finish before the next read, so only the download
        // receipt can confirm them.
        for (const id of variables.input.ids) {
          order.splice(order.indexOf(id), 1)
          chapters.find(c => c.id === id).isDownloaded = true
        }
      } else if (query.includes('result:dequeueChapterDownloads')) {
        for (const id of variables.input.ids) order.splice(order.indexOf(id), 1)
      }
      return reply({ downloadStatus: queue() })
    } })
  // One work's chapters leave the queue; the other tasks stay in their order.
  assert.deepEqual((await client.changeQueueGroup('cancel', 10, [2, 3], () => true)).queue.map(c => c.chapter.id), [9, 5])
  assert.deepEqual(writes, [{ ids: [2, 3] }])
  assert.deepEqual(order, [9, 5])
  // Another work's task, a chapter that already left the queue and a queued
  // task are all rejected before any write goes out.
  const before = writes.length
  await assert.rejects(client.changeQueueGroup('cancel', 10, [9], () => true), { kind: 'response' })
  await assert.rejects(client.changeQueueGroup('cancel', 10, [42], () => true), { message: 'queue_incomplete' })
  await assert.rejects(client.changeQueueGroup('retry', 10, [5], () => true), { message: 'queue_incomplete' })
  assert.equal(writes.length, before)
  // Retry reuses the batch enqueue. A retried task that vanished from the queue
  // needs isDownloaded, and the group keeps the order it already held.
  order.push(4)
  states.set(4, 'ERROR')
  chapters.push({ id: 4, mangaId: 10, name: 'C4', pageCount: 4, lastPageRead: 0, lastReadAt: '0',
    sourceOrder: 4, isDownloaded: false, isRead: false, isBookmarked: false })
  assert.deepEqual((await client.changeQueueGroup('retry', 10, [4], () => true)).queue.map(c => c.chapter.id), [9, 5])
  assert.deepEqual(order, [9, 5])
  assert.deepEqual(writes.slice(before), [{ ids: [4] }])
  assert.equal(chapters.find(c => c.id === 4).isDownloaded, true)
  // A write whose reply was lost is reported once, never replayed.
  lost = true
  const attempts = writes.length
  await assert.rejects(client.changeQueueGroup('cancel', 10, [5], () => true), { message: 'queue_incomplete' })
  assert.equal(writes.length, attempts + 1)
  assert.deepEqual(order, [9, 5])
})

test('a just-accepted library update may report idle before it starts, but stop and skipped jobs are terminal', async () => {
  const calls = []
  const idle = {isRunning:false, totalJobs:0, finishedJobs:0, skippedMangasCount:0}
  const statuses = [idle, {...idle, isRunning:true, totalJobs:3}, idle, {...idle, skippedMangasCount:3}]
  const client = new globals.SuwayomiClient({server:{id:'suwayomi-test',baseUrl:'http://127.0.0.1',authKind:'none'}},
    {async request({body}) {
      const {query} = JSON.parse(body)
      const action = query.match(/result:(\w+)/)[1]
      calls.push(action)
      const result = action === 'libraryUpdateStatus'
        ? {jobsInfo:statuses.shift(), mangaUpdates:[], categoryUpdates:[]} : {clientMutationId:null}
      return {status:200, body:JSON.stringify({data:{result}})}
    }})
  await client.updateLibrary(false)
  assert.equal((await client.updates()).jobsInfo.isRunning, true)
  await client.updateLibrary(true)
  assert.equal((await client.updates()).jobsInfo.isRunning, false)
  await client.updateLibrary(false, 3)
  assert.equal((await client.updates()).jobsInfo.skippedMangasCount, 3)
  assert.deepEqual(calls, ['updateLibrary','libraryUpdateStatus','libraryUpdateStatus','updateStop','libraryUpdateStatus',
    'updateLibrary','libraryUpdateStatus'])
})

test('a refused start checks status once, while a lost reply still allows a delayed job to appear', async () => {
  for (const code of [403, 503]) {
    const calls = []
    const client = new globals.SuwayomiClient({ server: { id: 'suwayomi-test', baseUrl: 'http://127.0.0.1', authKind: 'none' } },
      { async request({ body }) {
        const action = JSON.parse(body).query.match(/result:(\w+)/)[1]
        calls.push(action)
        if (action === 'updateLibrary') return { status: code, body: '{}' }
        const isRunning = calls.length > 2
        const jobsInfo = { isRunning, totalJobs: isRunning ? 1 : 0, finishedJobs: 0, skippedMangasCount: 0 }
        return { status: 200, body: JSON.stringify({data: {result: {jobsInfo, mangaUpdates: [], categoryUpdates: []}}}) }
      } })
    await assert.rejects(client.updateLibrary(false, 2), { code })
    assert.equal((await client.updates()).jobsInfo.isRunning, code === 503)
    assert.deepEqual(calls, code === 403 ? ['updateLibrary', 'libraryUpdateStatus'] :
      ['updateLibrary', 'libraryUpdateStatus', 'libraryUpdateStatus'])
  }
})

test('queue receipts distinguish cancellation and fast completion, including return from a deep chapter', async () => {
  let live = [500, 2]
  let done = Array.from({length: 151}, (_, i) => 499 - i)
  const manga = {id: 5, title: 'test'}
  const reads = []
  const client = new globals.SuwayomiClient({ server: { id: 'suwayomi-test', baseUrl: 'http://127.0.0.1', authKind: 'none' } },
    { async request({ body }) {
      const {query, variables} = JSON.parse(body)
      const reply = result => ({ status: 200, body: JSON.stringify({ data: { result } }) })
      const queue = () => ({state: 'STARTED', queue: live.map((id, position) =>
        ({position, state: 'QUEUED', progress: 0, tries: 0, manga, chapter: {id, name: String(id)}}))})
      if (query.includes('result:downloadStatus')) return reply(queue())
      if (query.includes('result:enqueueChapterDownloads')) {
        done.push(...variables.input.ids)
        return reply({downloadStatus: queue()})
      }
      reads.push(variables)
      const matches = done.filter(id => (!variables.ids || variables.ids.includes(id)) &&
        (!variables.id || id < variables.id)).sort((a,b) => b-a)
      return reply({nodes: matches.slice(0, variables.first).map(id => ({id, name: String(id), manga, isDownloaded: true})),
        pageInfo: {hasNextPage: matches.length > variables.first}})
    } })
  const show = async mode => Array.from((await client.completedDownloads(mode)).rows, r => r.chapter.id)
  await client.queue()
  assert.deepEqual(await show('refresh'), done.slice(0,50))
  assert.deepEqual(await show('more'), done.slice(0,100))
  assert.deepEqual(await show('refresh'), done.slice(0,100))
  const n = reads.length
  await show('poll')
  assert.equal(reads.length, n)
  live = []
  done.push(2)
  await client.queue()
  assert.deepEqual(await show('poll'), [2, ...done.slice(0,100)])
  assert.deepEqual([...reads.at(-1).ids], [500, 2])
  await client.enqueue([1])
  assert.deepEqual(await show('refresh'), [2, 1, ...done.slice(0,100)])
  assert.deepEqual(await show('more'), [2, 1, ...done.slice(0,150)])
  const final = await show('more')
  assert.equal(new Set(final).size, 153)
  assert.equal(final.length, 153)
  assert.equal(client.knownCompleted.before, undefined)
  done = [3]
  assert.deepEqual(await show('refresh'), [3])
  client.close()
  assert.equal(client.knownCompleted, undefined)
})

test('same-size insertions and removals must not splice offset pages from different lists', async () => {
  let firstId = 200
  const client = new globals.SuwayomiClient({ server: { id: 'suwayomi-test', baseUrl: 'http://127.0.0.1', authKind: 'none' } },
    { async request({ body }) {
      const { first, offset } = JSON.parse(body).variables
      const rows = Array.from({ length: 100 }, (_, index) => ({ id: firstId - index, inLibrary: true,
        title: 'Sample ' + index, mangaId: 1, manga: { id: 1, sourceId: '33' }, isRead: false, isDownloaded: false }))
      const result = { totalCount: rows.length, nodes: rows.slice(offset, offset + first),
        pageInfo: { hasNextPage: offset + first < rows.length } }
      return { status: 200, body: JSON.stringify({ data: { result } }) }
    } })
  const previous = (await client.releases(0)).nodes.at(-1).id
  for (const read of [async () => (await client.library(2, undefined, 'Sample', 50, previous)).mangas,
    async () => (await client.releases(50, false, 50, previous)).nodes,
    async () => (await client.releaseKeys(50, false, undefined, previous)).nodes]) {
    for (firstId of [201, 199]) await assert.rejects(read(), error => error.kind === 'pagination')
    firstId = 200
    const stable = await read()
    assert.deepEqual(stable.map(row => row.id), Array.from({ length: 50 }, (_, n) => 150 - n))
  }
})

test('a rejected repository edit cannot claim another client’s later addition on retry', async () => {
  const page = read('pages/SuwayomiManagement.ets')
  const methods = ['read', 'hasUrl', 'unresolvedAdd', 'saveStore', 'storeResultError', 'save'].map(name =>
    page.match(new RegExp('^  (?:private |async )*' + name + '\\([\\s\\S]*?^  }', 'm'))[0])
  const { Editor } = evaluate('export class Editor {\n' + methods.join('\n') + '\n}', { ...globals, s: key => key })
  const old = 'https://example.test/a/index.pb', next = 'https://example.test/c/index.pb'
  for (const applied of [false, true]) {
    const stores = new Set([old]), writes = []
    const client = {
      storeAddress: value => value, unresolvedStoreAdd: () => false,
      extensionStores: async () => [...stores].map(indexUrl => ({ indexUrl })),
      async changeStore(url, add) {
        writes.push([url, add])
        if (add) {
          if (applied) stores.add(url)
          throw Error('missing reply')
        }
        stores.delete(url)
      }
    }
    const editor = Object.assign(new Editor(), { client, live: true, routeVisibility: { shown: true },
      status: {}, editingUrl: old, draft: next, closeDialog() { this.closed = true } })
    await editor.save()
    assert.equal(editor.draftError, applied ? 'suwayomi_store_partial' : 'suwayomi_store_add_failed')
    if (!applied) stores.add(next) // another client adds it after the verified absence
    await editor.save()
    assert.deepEqual(writes, applied ? [[next, true], [old, false]] : [[next, true]])
    assert.equal(stores.has(old), !applied)
    assert.equal(stores.has(next), true)
    if (applied) assert.equal(editor.closed, true)
    else assert.equal(editor.draftError, 'suwayomi_store_duplicate')
  }
})

test('extension actions distinguish the whole catalogue even when search or retry shows one row', () => {
  const { ServerPackageNames } = evaluate(withoutImports(read('model/SuwayomiExtensions.ets')), globals)
  const offer = (pkgName, lang, name = 'Sunday Radio') => ({ pkgName, lang, name })
  const en = offer('test.en', 'en'), multi = offer('test.multi', 'all'), unique = offer('test.unique', 'en', 'Only')
  const first = offer('test.zh1', 'zh-CN'), second = offer('test.zh2', 'zh-Hans')
  const language = code => code === 'en' ? '英语' : code === 'all' ? '多语言' : '简体中文'
  const names = new ServerPackageNames([en, multi, first, second, unique], [en], language)
  assert.equal(names.full(en), 'Sunday Radio · 英语')
  const batch = new ServerPackageNames([en, multi, first, second, unique], [unique, multi, first, second], language)
  assert.equal(batch.full(unique), 'Only')
  assert.equal(batch.full(multi), 'Sunday Radio · 多语言')
  assert.equal(batch.full(first), 'Sunday Radio · 简体中文 · test.zh1')
  assert.equal(batch.full(second), 'Sunday Radio · 简体中文 · test.zh2')
  assert.equal(batch.scope(first, ''), batch.full(first))
  assert.equal(batch.scope(first, 'https://store.example'), batch.full(first) + ' · https://store.example')
  assert.equal(batch.scope(unique, ''), 'Only · test.unique')
  assert.equal(batch.failure('未完成安装', [unique]), '未完成安装')
  assert.equal(batch.failure('未完成安装', [multi]), '未完成安装 · Sunday Radio · 多语言')
  assert.equal(batch.failure('未完成更新', [first]), '未完成更新 · Sunday Radio · 简体中文 · test.zh1')
  assert.equal(batch.failure('未完成更新', [first, second]), '未完成更新')
})

test('server install, batch and repository details identify a store without displaying its private URL', () => {
  const actions = evaluate(withoutImports(read('model/SuwayomiExtensions.ets')), globals)
  const { confirmServerPackage } = evaluate(withoutImports(read('components/SuwayomiExtensionAction.ets')),
    { ...globals, ...actions, komaAlertOptions: value => value, ThemeConstants: {} })
  const indexUrl = 'https://github.com/keiyoushi/extensions/raw/repo/index.pb?token=private'
  const store = { indexUrl, name: 'Keiyoushi' }
  const item = { name: 'Komiic', pkgName: 'test.komiic', versionName: '1.6.11', storeIndexUrl: indexUrl, extensionStore: store }
  const names = new actions.ServerPackageNames([item], [item], code => code)
  let dialog
  confirmServerPackage({ showAlertDialog: options => { dialog = options } }, item, names, 'install', '安装', () => {}, () => {})
  assert.equal(dialog.title, '安装 · Komiic')
  assert.equal(dialog.message.split('\n')[0], 'Keiyoushi · v1.6.11')
  const label = actions.serverRepositoryLabel(store)
  assert.deepEqual(label, { title: 'Keiyoushi', subtitle: 'keiyoushi/extensions' })
  assert.equal(names.scope(item, label.title), 'Komiic · Keiyoushi')
  assert.equal(actions.serverRepositoryLabel(store, 'https://raw.githubusercontent.com/other/team/main/index.pb').title,
    'other/team')
  assert.deepEqual(actions.serverRepositoryLabel({ name: '', indexUrl: 'https://host.example:8443/private/index.pb?key=abc' }),
    { title: 'host.example:8443', subtitle: '' })
  assert.equal(actions.serverRepositoryLabel({ name: indexUrl, indexUrl }).title, 'keiyoushi/extensions')
  assert.equal(actions.serverRepositoryLabel({ name: 'github.com', indexUrl }).title, 'keiyoushi/extensions')
  assert.equal(actions.serverRepositoryLabel({ name: 'user:secret@host', indexUrl }).title, 'keiyoushi/extensions')
  assert.equal(actions.serverRepositoryLabel({ name: '', indexUrl: 'https://github.com.example/user/secret/raw/foo/bar' }).title,
    'github.com.example')
})

test('a second batch without a receipt is reconciled by query, then only actual failures are retried', async () => {
  const { applyServerPackages, pendingServerPackages, verifyServerPackages, ServerPackageNames } =
    evaluate(withoutImports(read('model/SuwayomiExtensions.ets')), globals)
  const entries = ['a','b','c'].map(pkgName => ({ pkgName, name: 'Radio', lang: pkgName, isInstalled: false, isObsolete: false,
    storeIndexUrl: 'https://store.example/repo.json', versionName: '1', versionCodeLong: '1' }))
  const writes = []
  const catalog = new Map(entries.map(item => [item.pkgName,item]))
  let lost = false
  const client = {
    get knownExtensions() { return [...catalog.values()] },
    async extension(id) { return catalog.get(id) },
    async extensions(refresh, verifyOnly) {
      assert.equal(refresh, false)
      if (lost) throw Error('offline')
      assert.equal(verifyOnly, true)
      return [...catalog.values()]
    },
    async changeExtension(id) {
      writes.push(id)
      if (!lost || id !== 'c') catalog.set(id, {...catalog.get(id), isInstalled: true})
      if (lost) throw Error('lost reply')
    }
  }
  const labels = new ServerPackageNames(entries, entries, lang => lang)
  const apply = offers => applyServerPackages(client, offers, 'install', () => true, () => {}, labels)
  assert.equal((await apply([entries[0]])).failed.length, 0)
  lost = true
  await assert.rejects(apply(entries), /offline/)
  assert.equal(pendingServerPackages(client).action, 'install')
  assert.equal(pendingServerPackages(client).names.full(entries[2]), 'Radio · c')
  // The server has accepted b, but its list is unreachable. Only a was
  // verified before this batch. A re-open must distinguish those states.
  assert.deepEqual(pendingServerPackages(client).catalog.map(row => row.isInstalled), [true,false,false])
  assert.equal(pendingServerPackages({}), undefined)
  await assert.rejects(verifyServerPackages(client), /offline/)
  await assert.rejects(apply([entries[2]]))
  assert.deepEqual(writes, ['a','b','c'])
  lost = false
  const confirmed = await verifyServerPackages(client)
  assert.deepEqual(confirmed.failed, [entries[2]])
  assert.equal(confirmed.skipped, 1)
  assert.equal(pendingServerPackages(client), undefined)
  assert.deepEqual(writes, ['a','b','c'])
  assert.equal((await apply(confirmed.failed)).failed.length, 0)
  assert.deepEqual(writes, ['a','b','c','c'])
})
