const assert = require('node:assert/strict')
const test = require('node:test')
const { globals, evaluate, read, withoutImports } = require('./remote_server_fixture.cjs')

function fixture() {
  const bindings = { ...globals }
  const sessions = { pending: [], suwayomiEraseRevision: () => 0, pendingSuwayomi() { return this.pending } }
  const session = { currentSuwayomiSession: () => client }
  Object.assign(bindings, { RemoteServerStore: session, appReaderSessionStore: () => sessions,
    BackupRestoreActivity: { isRestoring: () => false, revision: () => 1 } })
  for (const file of ['model/ComicModels', 'remote/SuwayomiModels', 'model/SourceMangaMigration',
    'model/SuwayomiSync', 'model/SuwayomiMigrationChapters', 'model/SuwayomiMigrationService']) {
    Object.assign(bindings, evaluate(withoutImports(read(file + '.ets')), bindings))
  }
  const work = (id, sourceId, shelf, categories) => ({
    id, title: 'Example', sourceId, source: id === 1 ? null : { id: sourceId, name: 'Second', contentWarning: 'SAFE' },
    inLibrary: shelf, categories: { nodes: categories.map(id => ({ id, isDefaultCategory: id === 0 })) },
    chapters: { totalCount: 4 },
  })
  // The first extension no longer exists. Its last stored catalogue is valid.
  const books = [null, work(1, '792932060924485302', true, [0, 4]), work(2, '5234610795363016972', false, [7])]
  const chapters = books.map(b => b && [1, 2, 3, 4].map(n => ({
    id: b.id * 100 + n, mangaId: b.id, sourceOrder: 4 - n, name: '第' + n + '話', chapterNumber: n,
    pageCount: 12, lastPageRead: 0, lastReadAt: '0', isRead: false, isBookmarked: false, isDownloaded: false,
  })))
  chapters[1][0].isRead = chapters[1][2].isRead = true
  chapters[1][2].isDownloaded = true
  Object.assign(chapters[1][1], { isBookmarked: true, lastReadAt: '100', lastPageRead: 7 })
  const calls = [], hooks = {}
  const reply = data => ({ status: 200, body: JSON.stringify({ data }) })
  const http = { async request({ body }) {
    const { query, variables: v } = JSON.parse(body)
    const book = books[v.id]
    if (query.includes('result:updateManga(')) {
      calls.push('shelf:' + v.id)
      book.inLibrary = v.value
      await hooks.membership?.(book)
      return reply({ result: { manga: book } })
    }
    if (query.includes('result:updateMangaCategories(')) {
      calls.push('groups:' + v.patch.addToCategories.join(','))
      for (const id of v.patch.addToCategories) book.categories.nodes.push({ id, isDefaultCategory: false })
      return reply({ result: { manga: book } })
    }
    if (query.includes('result:updateChapter')) {
      const changed = (v.ids ?? [v.id]).map(id => chapters[2].find(c => c.id === id))
      calls.push(Object.keys(v.patch)[0] + ':' + changed.map(row => row.id).join(','))
      for (const row of changed) {
        Object.assign(row, v.patch)
        if (v.patch.lastPageRead !== undefined) row.lastReadAt = '200'
      }
      hooks.chapter?.(changed, v.patch)
      return reply({ result: { chapters: changed, chapter: changed[0] } })
    }
    assert.ok(book && !query.includes('mutation'))
    const response = reply({ result: book, catalogue: { nodes: chapters[book.id] },
      target: books[v.targetId], targetChapters: { nodes: chapters[v.targetId] } })
    if (v.targetId) await hooks.final?.()
    else hooks.read?.(book)
    return response
  } }
  const client = new bindings.SuwayomiClient({ server: { id: 'remote', baseUrl: 'https://books.example', authKind: 'none' } }, http)
  const service = new bindings.SuwayomiMigrationService(client, () => true)
  const sync = new bindings.SuwayomiSync({ filesDir: '.' })
  const original = { sourceId: books[1].sourceId, comic: { id: bindings.suwayomiComicId('remote', 1) } }
  const prepare = () => service.prepare(original, 2, books[2].sourceId, () => {}, true)
  const commit = async (copy = false, readProgress = true, categories = true) => {
    const match = await prepare()
    return sync.migrate(client, match.original.id, match.comic.id, () => true,
      check => match.apply({ copy, readProgress, categories }, check))
  }
  const plan = (approved, copy = false, readProgress = true) => bindings.planChapters('remote',
    { manga: books[1], chapters: chapters[1] }, { manga: books[2], chapters: chapters[2] },
    { copy, readProgress, categories: true }, approved)
  return { books, chapters, client, commit, calls, hooks, sessions, session, plan }
}

test('move validates both works, merges category and chapter marks, preserves gaps and resets only the new resume offset', async () => {
  const { books, chapters, calls, commit, hooks, client } = fixture()
  hooks.chapter = () => { throw Error('lost response') }
  assert.equal(await commit(), 0)
  assert.deepEqual(calls, ['shelf:2', 'groups:4', 'isRead:201,203', 'isBookmarked:202', 'lastPageRead:202', 'shelf:1'])
  assert.deepEqual(books[2].categories.nodes.map(c => c.id), [7, 4])
  assert.deepEqual(chapters[2].map(c => c.isRead), [true, false, true, false])
  assert.equal(chapters[2][1].lastPageRead, 0)
  assert.equal(chapters[2][1].lastReadAt, '200')
  assert.equal(chapters[2][2].isDownloaded, false)
  assert.equal(chapters[1][1].lastPageRead, 7)
  assert.equal(chapters[1][2].isDownloaded, true)
  assert.equal(books[1].inLibrary, false)
  const landing = client.detailsPreview(2)
  assert.equal(landing.manga.inLibrary, true)
  assert.equal(landing.chapters[1].isBookmarked, true)
  assert.equal(landing.chapters[1].lastPageRead, 0)
})

test('copy preserves existing progress, retries only missing deltas, and honours disabled transfer options', async () => {
  const { books, chapters, calls, commit, hooks } = fixture()
  Object.assign(chapters[2][3], { isBookmarked: true, isRead: true, lastReadAt: '77', lastPageRead: 3 })
  await commit(true, false, false)
  assert.deepEqual(calls, ['shelf:2'])
  hooks.chapter = rows => { rows[1].isRead = false; throw Error('partial') }
  await assert.rejects(commit())
  assert.equal(books[1].inLibrary, true)
  delete hooks.chapter
  calls.length = 0
  await commit(true)
  assert.deepEqual(calls, ['isRead:203', 'isBookmarked:202'])
  assert.equal(books[1].inLibrary, true)
  assert.equal(chapters[2][3].lastPageRead, 3)
  assert.equal(chapters[2][3].isBookmarked, true)
})

test('changed catalogue, competing Web removal and a late local write each fence destructive work', async () => {
  const a = fixture()
  a.hooks.membership = () => { a.chapters[2][0].chapterNumber = 5 }
  await assert.rejects(a.commit(), /migration_source_changed/)
  assert.equal(a.calls.some(c => c.startsWith('isRead')), false)
  const b = fixture()
  b.hooks.final = async () => {
    b.books[2].inLibrary = false
    await b.client.manga(2)
  }
  await assert.rejects(b.commit(), /migration_source_changed/)
  assert.equal(b.books[1].inLibrary, true)
  const c = fixture()
  c.hooks.final = () => {
    c.client.imageHeaders = async () => { c.sessions.pending = [{}]; return {} }
  }
  await assert.rejects(c.commit(), /sync_local_busy/)
  assert.equal(c.books[1].inLibrary, true)
  const d = fixture()
  d.chapters[2][3].chapterNumber = 1
  // Both catalogues are complete. Duplicate numbers are an ambiguous
  // match, not a reason to download the catalogue again.
  await assert.rejects(d.commit(), /migration_chapter_mismatch/)
  assert.deepEqual(d.calls, [])
  for (const title of ['第 01 卷', '第一卷', '第１巻', '卷1', '卷一', 'Vol. 1',
    '第1卷（共12话）', '第1卷 [收录1-10话]', '单行本第01册', '上巻',
    '第1卷 第1话至第10话', '第１話～第１０話', 'Vol. 1 Ch 1-10']) {
    const volume = fixture()
    volume.chapters[1][0].name = title
    volume.chapters[2][0].name = '第1局 棋圣降临'
    await assert.rejects(volume.commit(), /migration_chapter_mismatch/, title)
    assert.deepEqual(volume.calls, [])
  }
  for (const [old, next] of [['第1卷 第1话', '第2卷 第1话'], ['Vol. 1 Chapter 1', 'Vol. 2 Chapter 1'],
    ['上卷 第一话', '下卷 第一话'], ['第1卷 第2话', '第1卷 第1话'],
    ['第1卷（上）', '第1卷（下）'], ['第1话（上）', '第1话（下）'],
    ['第1卷 第1话 + 第2话', '第1话'], ['第1话', '第1、2话']]) {
    const mismatch = fixture()
    mismatch.chapters[1][0].name = old
    mismatch.chapters[2][0].name = next
    await assert.rejects(mismatch.commit(), /migration_chapter_mismatch/, old + ' → ' + next)
    assert.deepEqual(mismatch.calls, [])
    assert.equal(await mismatch.commit(true), 1)
    assert.equal(mismatch.chapters[2][0].isRead, false)
  }
  const single = fixture()
  single.chapters[1][0].name = '第1卷 第１話'
  single.chapters[1][1].name = '第十二卷 第2话'
  single.chapters[2][1].name = '第12卷 第2话'
  single.chapters[1][2].name = '第3話（上）'
  single.chapters[2][2].name = '第3话(上)'
  await single.commit()
  assert.equal(single.chapters[2][0].isRead, true)
  assert.equal(single.chapters[2][2].isRead, true)
})

test('an unmapped resume cannot be hidden by an existing destination position', async () => {
  const { books, chapters, calls, commit } = fixture()
  Object.assign(chapters[1][1], { isBookmarked: false, chapterNumber: 402 })
  Object.assign(chapters[2][1], { lastPageRead: 5, lastReadAt: '45' })
  await assert.rejects(commit(), /migration_chapter_mismatch/)
  assert.deepEqual(calls, [])
  assert.equal(await commit(true), 1)
  assert.equal(books[1].inLibrary, true)
  assert.equal(chapters[2][1].lastPageRead, 5)
  chapters[1][1].isBookmarked = chapters[1][1].isRead = true
  assert.equal(await commit(true), 1)
  assert.equal(chapters[2][1].isBookmarked, false)
})

test('a Web removal while the final mutation is in flight never reports success or replays the move', async () => {
  for (const observed of [false, true]) {
    const { books, hooks, commit, calls, client } = fixture()
    hooks.membership = async book => {
      if (book.id !== 1) return
      books[2].inLibrary = false
      if (observed) await client.manga(2)
    }
    await assert.rejects(commit(), /migration_source_changed/)
    calls.length = 0
    await assert.rejects(commit(), /migration_source_changed/)
    assert.deepEqual(calls, [])
  }
})

test('a lost removal and failed confirmation can be resolved without replay only for the prepared pair', async () => {
  const { books, calls, commit, hooks } = fixture()
  hooks.membership = book => {
    if (book.id === 1) {
      hooks.read = () => { throw Error('offline') }
      throw Error('offline')
    }
  }
  await assert.rejects(commit())
  assert.equal(books[1].inLibrary, false)
  delete hooks.read
  calls.length = 0
  await assert.rejects(commit(false, false, false), /migration_source_changed/)
  await commit()
  assert.deepEqual(calls, [])
  const unknown = fixture()
  unknown.books[1].inLibrary = false
  await assert.rejects(unknown.commit(), /migration_source_changed/)
  assert.deepEqual(unknown.calls, [])
})

test('reserved approvals preserve local matches, copy omissions, move guards and destination resume', () => {
  const { chapters, plan, calls } = fixture()
  for (const row of chapters[2].slice(0, 2)) {
    row.chapterNumber += 10
    row.name = '第' + row.chapterNumber + '話'
  }
  for (const pairs of [[[101, 203], [102, 999]], [[101, 201], [102, 201]], [[102, 201], [101, 201]]]) {
    assert.throws(() => plan(new Map(pairs)), /migration_chapter_mismatch/)
    const copy = plan(new Map(pairs), true)
    assert.equal(copy.unmatched, 2)
    assert.deepEqual([...copy.read], [203])
    assert.equal(copy.bookmarks.size, 0)
    assert.equal(copy.resume, undefined)
  }
  const approved = new Map([[101, 202], [102, 201], [103, 202]])
  const result = plan(approved)
  assert.deepEqual([...result.read], [202, 203])
  assert.deepEqual([...result.bookmarks], [201])
  assert.equal(result.resume, 201)
  assert.equal(result.unmatched, 0)
  chapters[2][3].lastPageRead = 7
  assert.equal(plan(approved).resume, undefined)
  assert.throws(() => plan(new Map([[101, 201]])), /migration_chapter_mismatch/)
  assert.equal(plan(approved, false, false).read.size, 0)
  assert.deepEqual(calls, [])
})
