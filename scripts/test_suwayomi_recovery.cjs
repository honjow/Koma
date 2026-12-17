const assert = require('node:assert/strict')
const test = require('node:test')
const { globals, evaluate, read, withoutImports } = require('./remote_server_fixture.cjs')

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

test('a stale chapter badge, missing chapter and a lost reply cannot cause a duplicate enqueue or cancellation', async () => {
  const chapters = [1, 2, 3].map(id => ({ id, mangaId: 10, name: 'C' + id, pageCount: 4, lastPageRead: 0,
    lastReadAt: '0', sourceOrder: id, isDownloaded: id === 1, isRead: false, isBookmarked: false }))
  const order = [2, 9]
  let sourceId = '33'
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
        const owner = {id: variables.id, sourceId}
        return { status: 200, body: JSON.stringify({ data: { result, status, owner } }) }
      }
      if (query.includes('result:downloadStatus')) return reply(queue())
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

test('a second batch without a receipt is reconciled by query, then only actual failures are retried', async () => {
  const { applyServerPackages, pendingServerPackages, verifyServerPackages } =
    evaluate(withoutImports(read('model/SuwayomiExtensions.ets')), globals)
  const entries = ['a','b','c'].map(pkgName => ({ pkgName, isInstalled: false, isObsolete: false,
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
  const apply = offers => applyServerPackages(client, offers, 'install', () => true, () => {})
  assert.equal((await apply([entries[0]])).failed.length, 0)
  lost = true
  await assert.rejects(apply(entries), /offline/)
  assert.equal(pendingServerPackages(client).action, 'install')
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
