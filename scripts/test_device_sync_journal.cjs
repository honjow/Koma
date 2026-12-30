const assert = require('node:assert/strict')
const test = require('node:test')
const fs = require('node:fs')
const path = require('node:path')
const { randomUUID } = require('node:crypto')

// Reuse the existing ArkTS loader; execute production Journal, Engine and HTTP adapter.
// Only NetworkKit, native credentials and owner persistence are host substitutes.
const support = new Function('require', '__dirname',
  fs.readFileSync(path.join(__dirname, 'test_device_sync.cjs'), 'utf8') +
  '\nreturn { ts, compile, transpile, wire, facts, data, journal, metrics, planner, engineFixture, runtimeFixture, A, B, C, dot, edit };')(
  name => name === 'node:test' ? () => {} : require(name), __dirname)
const { ts, compile, transpile, wire, facts, data, journal, metrics, planner, engineFixture, runtimeFixture, A, B, C, dot, edit } = support
const models = compile('../remote/WebDavModels')
const xml = compile('../remote/WebDavClient', {
  './WebDavModels': models, './PrivateLibraryRequest': compile('../remote/PrivateLibraryRequest'),
})
const imageSortUtils = compile('../import/ImageSortUtils')
const localLibraryMetadata = compile('../model/LocalLibraryMetadataService', { '../import/ImageSortUtils': imageSortUtils })
// Device sync must preserve chapter identities without applying a device-local reading order.
const localOrderPort = { chapterOrderLocalStore: {
  resolveComic: () => assert.fail('Sync must not read local shelf order overrides'),
  resolve: () => assert.fail('Sync must not read local source order overrides'),
} }

test('sync staging bounds both file passes and keeps the previous file on short or corrupt I/O', async t => {
  const root = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'koma-stage-'))
  t.after(() => fs.rmSync(root, { recursive: true, force: true }))
  const target = path.join(root, 'state.json')
  let fault = '', largestRead = 0, largestWrite = 0, reads = 0, opens = 0
  const fileIo = {
    OpenMode: { WRITE_ONLY: 1, CREATE: 2, TRUNC: 4, READ_ONLY: 0 },
    openSync(name, mode) { opens++; return { fd: fs.openSync(name, mode ? 'w' : 'r') } },
    closeSync: file => fs.closeSync(file.fd), fsyncSync: fs.fsyncSync,
    accessSync: fs.existsSync, renameSync: fs.renameSync, unlinkSync: fs.unlinkSync, statSync: fs.statSync,
    writeSync(fd, text) {
      largestWrite = Math.max(largestWrite, Buffer.byteLength(text))
      return fs.writeSync(fd, fault === 'short' ? text.slice(1) : text)
    },
    readSync(fd, bytes, { length }) {
      largestRead = Math.max(largestRead, length)
      const count = fs.readSync(fd, Buffer.from(bytes), 0, fault === 'short-read' ? length - 1 : length, null)
      if (++reads === 2 && fault === 'corrupt') new Uint8Array(bytes)[0] ^= 1
      return count
    },
  }
  const persistence = compile('../model/AppFileTextPersistence', {
    '@kit.CoreFileKit': { fileIo }, '@kit.ArkTS': { buffer: Buffer },
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { exception() {} } },
  })
  const { writeSyncParts } = compile('DeviceSyncStorage', {
    '@kit.CoreFileKit': { fileIo }, '@kit.AssetStoreKit': {},
    '@kit.ArkTS': { util: {}, taskpool: { execute: async (fn, ...args) => fn(...args) } },
    '../model/AppFileTextPersistence': persistence,
    './DeviceSyncFacts': facts, './DeviceSyncWire': wire, './DeviceSyncWebDav': {},
  })
  const parts = ['["', 'a'.repeat(65533), '\uD83D', '', '\uDCDA', '中文🍋'.repeat(160000), '"]']
  await writeSyncParts(target, parts)
  assert.equal(fs.readFileSync(target, 'utf8'), parts.join(''))
  assert.ok(largestWrite < 256 * 1024 && largestRead < 256 * 1024 && reads > 1)
  assert.equal(opens, 2)
  for (fault of ['short', 'corrupt', 'short-read']) {
    reads = 0
    fs.writeFileSync(target, 'previous')
    await assert.rejects(writeSyncParts(target, parts), /Incomplete/)
    assert.equal(fs.readFileSync(target, 'utf8'), 'previous')
    assert.equal(fs.existsSync(target + '.tmp'), false)
  }
})

async function openState(DeviceSyncStorage, directory) {
  const storage = new DeviceSyncStorage(directory)
  await storage.prepare()
  return storage
}

async function publishReceipt(storage, change) {
  const receipt = await storage.prepareReceipt(change, () => {})
  try { receipt.publish() } finally { await receipt.dispose() }
}

test('cold state restores receipts and keeps group patches deferred against the pinned checkpoint', async () => {
  const directory = '/indexed-state'
  const path = directory + '/device-sync-state.v1.json'
  const group = { id: 'reading', facts: [facts.emptySyncFact('一')], baseline: [{ key: '一', value: '原件' }], pending: [] }
  const connection = { credential: '', endpointIdentity: 'local', space: A, revision: 1, manifestHash: '',
    selected: ['reading'], automatic: true, reviewRequired: false, lastSuccess: 0, lastError: '', groups: [group] }
  const checkpoint = { schema: 1, replica: A, counter: 0, probes: [], active: connection, journalGeneration: B }
  const files = new Map([[path, JSON.stringify(checkpoint)]])
  let indexed = 0
  const fileIo = {
    accessSync: name => files.has(name), readText: async name => files.get(name),
    renameSync: (from, to) => { files.set(to, files.get(from)); files.delete(from) },
    unlink: async name => files.delete(name),
  }
  const { DeviceSyncStorage, prepareSyncGroup, prepareSyncFacts } = compile('DeviceSyncStorage', {
    'libkoma_sync_checkpoint.so': { default: { checkpointOutline(raw) {
      indexed++
      const header = JSON.parse(raw)
      const rows = header.active.groups[0]
      const ranges = ['facts', 'baseline'].map((key, index) => {
        const value = JSON.stringify(rows[key])
        const start = raw.indexOf(value, raw.indexOf('"' + key + '":'))
        const offset = Buffer.byteLength(raw.slice(0, start))
        const end = offset + Buffer.byteLength(value)
        rows[key] = [index]
        return [0, offset, end, offset + 1, end - 1]
      })
      return { header: JSON.stringify(header), ranges }
    } } },
    '@kit.CoreFileKit': { fileIo }, '@kit.AssetStoreKit': {},
    '@kit.ArkTS': { util: { generateRandomUUID: randomUUID },
      taskpool: { execute: async (fn, ...args) => fn(...args) } },
    '../model/AppFileTextPersistence': { writeAppTextFile: (name, body) => files.set(name, body) },
    './DeviceSyncFacts': facts, './DeviceSyncWire': wire, './DeviceSyncWebDav': {},
  })
  const writer = await openState(DeviceSyncStorage, directory)
  await prepareSyncGroup(writer.load().active.groups[0], new metrics.DeviceSyncSliceBudget(() => {}))
  await publishReceipt(writer, state => {
    state.localReceipt = 'new-receipt'
    state.active.groups[0] = { ...state.active.groups[0], baseline: [{ key: '一', value: '已修改' }] }
  })
  await writer.releaseCheckpointFile()
  const saved = await openState(DeviceSyncStorage, directory)
  assert.equal(indexed, 1)
  assert.equal(saved.load().localReceipt, 'new-receipt')
  const stored = saved.load().active.groups[0]
  assert.equal(stored.facts.length, 0)
  assert.equal(stored.baseline.length, 0)
  files.set(path, JSON.stringify({ ...checkpoint, journalGeneration: C, active: { ...connection,
    groups: [{ ...group, baseline: [{ key: '一', value: '替换后' }] }] } }))
  const budget = new metrics.DeviceSyncSliceBudget(() => {})
  await prepareSyncFacts(stored, budget)
  assert.deepEqual(stored.facts, group.facts)
  assert.equal(stored.baseline.length, 0)
  assert.equal(prepareSyncFacts(stored, budget), undefined)
  await prepareSyncGroup(stored, new metrics.DeviceSyncSliceBudget(() => {}))
  assert.deepEqual(stored.facts, group.facts)
  assert.deepEqual(stored.baseline, [{ key: '一', value: '已修改' }])
  await saved.releaseCheckpointFile()
  const replacement = await openState(DeviceSyncStorage, directory)
  assert.equal(indexed, 2)
  assert.equal(replacement.load().localReceipt, undefined)
  const replaced = replacement.load().active.groups[0]
  await prepareSyncGroup(replaced, new metrics.DeviceSyncSliceBudget(() => {}))
  assert.deepEqual(replaced.baseline, [{ key: '一', value: '替换后' }])
  await replacement.releaseCheckpointFile()
})

test('old connection groups stay recoverable through cold load, checkpoint and journal replay', async () => {
  const directory = '/connection-archives'
  const file = directory + '/device-sync-state.v1.json'
  const group = { id: 'reading', facts: [facts.emptySyncFact('带转义\"key')], pending: [],
    baseline: [{ key: 'old-position', value: '"12"\n' }] }
  const archive = endpointIdentity => ({ endpointIdentity, credential: '', space: endpointIdentity, revision: 2,
    manifestHash: '', selected: ['reading'], automatic: false, reviewRequired: false, lastSuccess: 0, lastError: '',
    groups: [structuredClone(group)] })
  const archives = [archive('one'), archive('two')]
  const files = new Map([[file, JSON.stringify({ schema: 1, replica: A, counter: 1, probes: [], archives })]])
  const fileIo = {
    accessSync: file => files.has(file),
    readText: async file => files.get(file),
    renameSync: (from, to) => { assert.ok(files.has(from)); files.set(to, files.get(from)); files.delete(from) },
    unlink: async file => files.delete(file),
  }
  const { DeviceSyncStorage, openSyncArchive } = compile('DeviceSyncStorage', {
    'libkoma_sync_checkpoint.so': { default: { checkpointOutline(raw) {
      // The native scanner is checked separately. Supply its offsets for this
      // fixture's known serialization so the storage path exercises slicing.
      const records = JSON.parse(raw).archives
      if (!records?.length) return { header: raw, ranges: [] }
      let next = raw.indexOf('"archives":')
      let origin = 0
      let header = ''
      const ranges = records.map((record, index) => {
        const body = JSON.stringify(record.groups)
        const group = raw.indexOf('"groups":', next)
        const from = group + '"groups":'.length
        assert.ok(group >= next && raw.startsWith(body, from))
        next = from + body.length
        header += raw.slice(origin, from) + JSON.stringify([index])
        origin = next
        return [1, Buffer.byteLength(raw.slice(0, from)), Buffer.byteLength(raw.slice(0, next))]
      })
      return { header: header + raw.slice(origin), ranges }
    } } },
    '@kit.CoreFileKit': { fileIo }, '@kit.AssetStoreKit': {},
    '@kit.ArkTS': { util: { generateRandomUUID: randomUUID },
      taskpool: { execute: async (worker, ...args) => structuredClone(worker(...args)) } },
    '../model/AppFileTextPersistence': { writeAppTextFile: (file, body) => files.set(file, body) },
    './DeviceSyncFacts': facts, './DeviceSyncWire': wire, './DeviceSyncWebDav': {},
  })
  const storage = new DeviceSyncStorage(directory)
  await storage.prepare()
  // Legacy JSON omits optional fields that copySyncConnection supplies as undefined.
  assert.deepEqual(JSON.parse(JSON.stringify(await openSyncArchive(storage.load().archives[0]))), archives[0])
  await publishReceipt(storage, state => { state.counter++ })
  const checkpoint = files.get(file)
  assert.deepEqual(JSON.parse(checkpoint).archives, archives)
  await storage.updateInBackground(state => {
    state.archives = state.archives.slice(1)
    return true
  }, () => {})
  assert.equal(files.get(file), checkpoint)
  const reopened = new DeviceSyncStorage(directory)
  await reopened.prepare()
  const receipt = await reopened.prepareReceipt(async state => {
    state.active = await openSyncArchive(state.archives[0])
    state.archives = []
  }, () => {})
  receipt.publish()
  await receipt.dispose()
  assert.deepEqual((await openState(DeviceSyncStorage, directory)).load().active, archives[1])

  const large = archive('large')
  large.groups[0].baseline[0].value = '旧连接记录'.repeat(60000)
  await publishReceipt(reopened, state => { state.archives = [structuredClone(large)] })
  await reopened.updateInBackground(state => {
    state.archives = state.archives.concat(archive('three'))
    return true
  }, () => {})
  assert.deepEqual(JSON.parse(files.get(file)).archives, [large, archive('three')])
  const compacted = new DeviceSyncStorage(directory)
  await compacted.prepare()
  assert.deepEqual((await openSyncArchive(compacted.load().archives[0])).groups, large.groups)
})

function stagedStorage() {
  const files = new Map()
  let staged
  let resume
  let blocked = false
  const fileIo = {
    accessSync: file => files.has(file),
    readTextSync: file => files.get(file),
    readText: async file => files.get(file),
    renameSync: (from, to) => {
      assert.ok(files.has(from))
      files.set(to, files.get(from))
      files.delete(from)
    },
    unlink: async file => files.delete(file),
  }
  const { DeviceSyncStorage } = compile('DeviceSyncStorage', {
    '@kit.CoreFileKit': { fileIo }, '@kit.AssetStoreKit': {},
    '@kit.ArkTS': { util: { generateRandomUUID: randomUUID }, taskpool: {
      async execute(worker, ...args) {
        const result = worker(...args)
        if (blocked) {
          blocked = false
          await new Promise(resolve => { resume = resolve; staged() })
        }
        return result
      },
    } },
    '../model/AppFileTextPersistence': { writeAppTextFile: (file, body) => files.set(file, body) },
    './DeviceSyncFacts': facts, './DeviceSyncWire': wire, './DeviceSyncWebDav': {},
  })
  const pauseNext = () => new Promise(resolve => { blocked = true; staged = resolve })
  return { DeviceSyncStorage, files, pauseNext, resume: () => resume() }
}

test('Huawei success updates preserve old groups and cannot replay over a new configuration', async () => {
  const { DeviceSyncStorage, files, pauseNext, resume } = stagedStorage()
  const path = '/cloud/huawei-sync-state.v1.json'
  const groups = [{ id: 'reading', facts: [], baseline: [{ key: 'legacy', value: '旧'.repeat(100000) }], pending: [] }]
  const active = { credential: '', endpointIdentity: 'huawei-cloud-rdb', space: A, revision: 0, manifestHash: '',
    selected: ['reading'], automatic: true, enabled: true, reviewRequired: false, lastSuccess: 5, lastError: 'old', groups }
  files.set(path, JSON.stringify({ schema: 1, replica: B, counter: 3, probes: [], active }))
  const open = () => new DeviceSyncStorage('/cloud', true)
  const save = async (store, time) => {
    const receipt = await store.prepareCloudSuccess(time, () => {})
    try { receipt.publish() } finally { await receipt.dispose() }
  }
  await save(open(), 10)
  const base = files.get(path)
  await save(open(), 20)
  const store = open()
  assert.equal(store.load().active.lastSuccess, 20)
  assert.equal(store.load().active.lastError, '')
  assert.deepEqual(store.load().active.groups, groups)
  assert.ok(files.get(path) === base, 'a later timestamp must not rewrite the original groups')
  const paused = pauseNext()
  const pending = save(store, 30)
  await paused
  store.updateCloud(state => { state.active.enabled = false })
  resume()
  await assert.rejects(pending, /sync_local_changed/)
  assert.equal(open().load().active.enabled, false)
  assert.equal(open().load().active.lastSuccess, 20)
  store.updateCloud(state => { state.active.enabled = true; state.active.lastSuccess = 0 })
  assert.equal(open().load().active.lastSuccess, 0)
  await save(open(), 40)
  assert.equal(open().load().active.lastSuccess, 40)
  assert.deepEqual(open().load().active.groups, groups)
})

test('a staged sync state cannot overwrite a newer local write or publish after cancellation', async () => {
  const path = '/test/device-sync-state.v1.json'
  const { DeviceSyncStorage, files, pauseNext, resume } = stagedStorage()
  const storage = new DeviceSyncStorage('/test')
  await storage.prepare()
  const reopen = async () => (await openState(DeviceSyncStorage, '/test')).load()
  const durable = value => JSON.parse(JSON.stringify(value))
  await publishReceipt(storage, state => {
    state.counter = 1
    const group = { id: 'reading',
      facts: Array.from({ length: 130 }, (_, i) => facts.emptySyncFact('测试,"[]' + i)),
      baseline: [{ key: 'baseline', value: '"\n' }], pending: [] }
    const connection = { credential: '', space: 'old', endpointIdentity: 'old', revision: 7, manifestHash: '',
      selected: ['reading'], automatic: true, reviewRequired: false, lastSuccess: 0, lastError: '', groups: [group] }
    state.archivedIntents = [{ connection, expected: '', sent: true, groupRevisions: [],
      applies: [{ group: 'reading', changes: group.baseline }], staged: [group] }]
  })
  const firstStage = pauseNext()
  const saving = storage.updateInBackground(state => { state.counter += 1; return true }, () => {})
  await firstStage
  await publishReceipt(storage, state => { state.counter = 5 })
  resume()
  await saving
  assert.equal((await reopen()).counter, 6)
  assert.equal(storage.load().counter, 6)
  assert.deepEqual(durable(await reopen()), durable(storage.load()))
  assert.equal(JSON.parse(files.get(path)).counter, 1, 'both competing writes only publish changes')

  let allowed = true
  const secondStage = pauseNext()
  const cancelled = storage.updateInBackground(state => { state.counter = 9; return true }, () => {
    if (!allowed) throw new Error('sync_connection_changed')
  })
  await secondStage
  allowed = false
  resume()
  await assert.rejects(cancelled, /sync_connection_changed/)
  assert.equal((await reopen()).counter, 6)
  assert.equal(files.has(path + '.background'), false)

  await publishReceipt(storage, state => { state.archivePending = [{ endpointIdentity: 'endpoint', space: A,
    path: 'attempt', startedAt: 1, checks: 1, awaitingListing: true }] })
  const original = storage.load()
  const thirdStage = pauseNext()
  const updating = storage.updateInBackground(state => {
    state.archivePending[0].checks = 2
    state.archivePending[0].awaitingListing = false
    return true
  }, () => { if (storage.load() !== original) throw new Error('sync_local_changed') })
  await thirdStage
  assert.equal(original.archivePending[0].checks, 1)
  assert.equal(original.archivePending[0].awaitingListing, true)
  await publishReceipt(storage, state => { state.counter = 7 })
  resume()
  await assert.rejects(updating, /sync_local_changed/)
  assert.equal(storage.load().archivePending[0].checks, 1)
  assert.equal((await reopen()).archivePending[0].awaitingListing, true)

  const receipt = await storage.prepareReceipt(state => { state.localReceipt = 'prepared' }, () => {})
  assert.equal(storage.load().localReceipt, undefined)
  assert.equal((await reopen()).localReceipt, undefined)
  assert.equal(JSON.parse(files.get(path + '.receipt')).change.fields.localReceipt.value, 'prepared')
  await storage.updateInBackground(state => { state.counter = 8; return true }, () => {})
  assert.throws(() => receipt.publish(), /sync_local_changed/)
  await receipt.dispose()
  assert.equal(files.has(path + '.receipt'), false)
  const retry = await storage.prepareReceipt(state => { state.localReceipt = 'committed' }, () => {})
  retry.publish()
  await retry.dispose()
  assert.equal(storage.load().counter, 8)
  assert.equal((await reopen()).localReceipt, 'committed')
  assert.equal(files.has(path + '.receipt'), false)

  let resumePreparation
  let markPreparing
  const preparing = new Promise(resolve => { markPreparing = resolve })
  const afterPreparation = storage.updateInBackground(async state => {
    if (state.counter === 8) await new Promise(resolve => { resumePreparation = resolve; markPreparing() })
    state.counter++
    return true
  }, () => {})
  await preparing
  await publishReceipt(storage, state => { state.counter = 10 })
  resumePreparation()
  await afterPreparation
  assert.equal((await reopen()).counter, 11)
  assert.deepEqual(durable(await reopen()), durable(storage.load()))

  const generation = JSON.parse(files.get(path)).journalGeneration
  for (let counter = 12; counter <= 80; counter++) {
    await storage.updateInBackground(state => { state.counter = counter; return true }, () => {})
  }
  assert.notEqual(JSON.parse(files.get(path)).journalGeneration, generation)
  assert.equal((await reopen()).counter, 80)
  assert.deepEqual(durable(await reopen()), durable(storage.load()))
})

test('reading receipt stages only its changes and rebases after a concurrent durable write', async () => {
  const files = new Map()
  const file = '/reading-delta/device-sync-state.v1.json'
  const fileIo = { accessSync: name => files.has(name),
    readText: async name => files.get(name),
    renameSync: (from, to) => { assert.ok(files.has(from)); files.set(to, files.get(from)); files.delete(from) },
    unlink: async name => files.delete(name) }
  let pause, entered, transfers = []
  const stageStarted = new Promise(resolve => { entered = resolve })
  const { DeviceSyncStorage } = compile('DeviceSyncStorage', {
    '@kit.CoreFileKit': { fileIo }, '@kit.AssetStoreKit': {},
    '@kit.ArkTS': { util: { generateRandomUUID: randomUUID }, taskpool: { async execute(worker, ...args) {
      const result = worker(...structuredClone(args))
      if (String(args[0]).endsWith('.background')) {
        transfers.push(JSON.parse(args.at(-1).join('')))
        if (transfers.length === 1) await new Promise(resolve => { pause = resolve; entered() })
      }
      return result
    } } },
    '../model/AppFileTextPersistence': { writeAppTextFile: (name, content) => files.set(name, content) },
    './DeviceSyncFacts': facts, './DeviceSyncWire': wire, './DeviceSyncWebDav': {},
  })
  const storage = new DeviceSyncStorage('/reading-delta')
  await storage.prepare()
  await publishReceipt(storage, state => {
    state.replica = A
    state.active = { credential: 'fixture', space: 'test', endpointIdentity: 'endpoint', revision: 0, manifestHash: '',
      selected: ['reading', 'shelf'], automatic: true, reviewRequired: false, lastSuccess: 0, lastError: '',
      groups: [{ id: 'reading', facts: [facts.emptySyncFact('page'), facts.emptySyncFact('other')],
        pending: [], baseline: [{ key: 'page', value: 'old' }] },
        { id: 'shelf', facts: [facts.emptySyncFact('shelf-book')], baseline: [], pending: [] }] }
  })
  const saving = storage.updateInBackground(state => {
    const reading = state.active.groups.find(row => row.id === 'reading')
    const version = dot(A, ++state.counter)
    const editPage = edit(reading.facts[0], version, 'delete', '')
    state.active.groups = state.active.groups.filter(row => row !== reading).concat({
      ...reading, facts: [editPage, reading.facts[1]], baseline: [], pending: [{ key: 'page', version }],
    })
    state.readingReceipts = [{ key: 'page', id: 'received', version }]
    return true
  }, () => {}, true)
  await stageStarted
  await publishReceipt(storage, state => { state.counter = 7; state.active.lastSuccess = 123 })
  pause()
  await saving
  assert.deepEqual(transfers.map(({ change }) => change.fields.active.fields.groups.rows.changed
    .find(row => row.key === 'reading').change.fields.facts.rows.changed.map(row => row.key)), [['page'], ['page']])
  const reopened = await openState(DeviceSyncStorage, '/reading-delta')
  assert.deepEqual(JSON.parse(JSON.stringify(reopened.load())), JSON.parse(JSON.stringify(storage.load())))
  assert.equal(JSON.parse(files.get(file)).counter, 0)
  assert.equal(storage.load().active.lastSuccess, 123)
  assert.equal(storage.load().readingReceipts[0].version.sequence, 8)
})

test('a legacy large book library is checkpointed once and a recoverable reading plan saves just the edited page', async () => {
  const directory = '/legacy-large'
  const path = directory + '/device-sync-state.v1.json'
  const active = { credential: 'fixture', space: 'test', endpointIdentity: 'endpoint', revision: 0, manifestHash: '',
    selected: ['reading', 'shelf'], automatic: true, reviewRequired: false, lastSuccess: 0, lastError: '',
    groups: [{ id: 'reading', facts: [], baseline: [], pending: [] },
      { id: 'shelf', facts: Array.from({ length: 100 }, (_, i) =>
        edit(facts.emptySyncFact('planned-' + i), dot(A, i + 1), 'set', '复用待写入值'.repeat(600))),
        pending: [],
        baseline: Array.from({ length: 4000 }, (_, i) => ({ key: 'book-' + i, value: '书架数据'.repeat(800) })) }] }
  const legacy = JSON.stringify({ schema: 1, replica: A, counter: 0, probes: [], active })
  const files = new Map([[path, legacy]])
  const fileIo = {
    accessSync: name => files.has(name),
    readText: async name => files.get(name),
    renameSync: (from, to) => { assert.ok(files.has(from)); files.set(to, files.get(from)); files.delete(from) },
    unlink: async name => files.delete(name),
  }
  const { DeviceSyncStorage } = compile('DeviceSyncStorage', {
    '@kit.CoreFileKit': { fileIo }, '@kit.AssetStoreKit': {},
    '@kit.ArkTS': { util: { generateRandomUUID: randomUUID }, taskpool: { async execute(worker, ...args) {
      return worker(...structuredClone(args))
    } } },
    '../model/AppFileTextPersistence': { writeAppTextFile: (name, body) => files.set(name, body) },
    './DeviceSyncFacts': facts, './DeviceSyncWire': wire, './DeviceSyncWebDav': {},
  })
  const storage = new DeviceSyncStorage(directory)
  await storage.prepare()
  const reopen = async () => (await openState(DeviceSyncStorage, directory)).load()
  assert.equal((await reopen()).active.groups[1].baseline.length, 4000)
  await storage.updateInBackground(state => { state.active.lastSuccess = 1; return true }, () => {})
  const checkpoint = files.get(path)
  assert.ok(checkpoint.length >= legacy.length)
  const receipt = await storage.prepareReceipt(state => {
    const page = { key: 'chapter-page', value: '12' }
    const reading = { ...state.active.groups[0], baseline: [page] }
    const connection = { ...state.active, manifestHash: 'new-head', groups: [reading, state.active.groups[1]] }
    state.intent = { connection, expected: '', sent: false, groupRevisions: [], staged: state.active.groups,
      applies: [{ group: 'reading', changes: [page] }, { group: 'shelf', changes: connection.groups[1].facts
        .map(row => ({ key: row.key, value: row.values[0].value })) }] }
  }, () => {})
  assert.equal((await reopen()).intent, undefined)
  receipt.publish()
  await receipt.dispose()
  assert.equal(files.get(path), checkpoint)
  assert.ok(files.get(path + '.delta-1').length < 4096)
  const reloaded = await reopen()
  assert.equal(reloaded.intent.connection.groups[0].baseline[0].value, '12')
  assert.deepEqual(reloaded.intent.staged[0].baseline, [])
  assert.deepEqual(reloaded.intent.connection.groups[1], active.groups[1])
  assert.deepEqual(JSON.parse(JSON.stringify(reloaded)), JSON.parse(JSON.stringify(storage.load())))

  await storage.updateInBackground(state => {
    const shelf = state.active.groups[1]
    const baseline = shelf.baseline.slice()
    baseline.splice(2000, 0, { key: 'book-added', value: 'new' })
    state.active.groups[1] = { ...shelf, baseline }
    return true
  }, () => {})
  assert.equal(files.get(path), checkpoint)
  assert.ok(files.get(path + '.delta-2').length < 4096)
  assert.deepEqual((await reopen()).active.groups[1].baseline.slice(1999, 2002).map(row => row.key),
    ['book-1999', 'book-added', 'book-2000'])
  assert.deepEqual((await reopen()).intent.connection.groups[1].baseline, active.groups[1].baseline)

  await storage.updateInBackground(state => {
    const shelf = state.active.groups[1]
    state.active.groups[1] = { ...shelf, baseline: shelf.baseline.slice().reverse() }
    return true
  }, () => {})
  assert.equal(files.get(path), checkpoint)
  assert.ok(files.get(path + '.delta-3').length < 25_000)
  assert.deepEqual((await reopen()).active.groups[1].baseline, storage.load().active.groups[1].baseline)

  await storage.updateInBackground(state => {
    const shelf = state.active.groups[1]
    state.active.groups[1] = { ...shelf, baseline: shelf.baseline.concat({ key: 'book-100', value: 'duplicate' }) }
    return true
  }, () => {})
  assert.equal(files.get(path), checkpoint)
  assert.ok(files.get(path + '.delta-4').length < 4096)
  assert.deepEqual((await reopen()).active.groups[1].baseline, storage.load().active.groups[1].baseline)

  // A previous plan reached the server, but more local progress arrived
  // before it could be applied. Advancing the head must keep these rows.
  const latest = Array.from({ length: 1200 }, (_, i) => ({ key: 'position-' + i, value: '页'.repeat(256) }))
  await storage.updateInBackground(state => {
    state.active.groups[0] = { ...state.active.groups[0], baseline: latest }
    state.intent = { ...state.intent, shared: true, sent: true }
    return true
  }, () => {})
  const afterReading = files.get(path)
  const { engine } = engineFixture().replica(A)
  engine.storage = storage
  await engine.rememberRemote('test', { manifest: { space: 'test', revision: 1 }, hash: 'new-head' }, noop, true)
  const recovered = await reopen()
  assert.equal(recovered.intent, undefined)
  assert.equal(recovered.active.manifestHash, 'new-head')
  assert.deepEqual(recovered.active.groups[0].baseline, latest)
  assert.ok(files.get(path) === afterReading, 'recording just the remote head must not rewrite the entire checkpoint')
})

const noop = () => {}
const clone = value => structuredClone(value)
const response = (status, body = '') => ({ responseCode: status,
  result: Uint8Array.from(Buffer.from(body)).buffer, header: {} })

function transportFixture(directoryUrl = 'https://local-fixture.invalid', uptime) {
  const draft = { directory: directoryUrl, username: '', password: '' }
  const directory = draft.directory + '/'
  const root = directory + 'koma-device-sync-v2/'
  const sharedRoot = directory + 'koma-device-sync-v5/'
  const writerRoot = directory + 'koma-device-sync-v3/'
  const writerRootV4 = directory + 'koma-device-sync-v4/'
  const legacy = directory + 'koma-device-sync-v1/'
  const files = new Map()
  const directories = new Set([directory, root])
  const trace = []
  const faults = []
  const archivePending = new Map()
  const pendingPort = {
    async loadPending() { return [...archivePending.values()].map(value => ({ ...value })) },
    async recordPending(value) { archivePending.set(value.path, { ...value }) },
    async forgetPending(path) { archivePending.delete(path) },
    async deferPending(path, startedAt, nextCheckAt, checks, awaitingListing) {
      const old = archivePending.get(path)
      if (old?.startedAt === startedAt) archivePending.set(path, { ...old, nextCheckAt, checks, awaitingListing })
    },
    async recordSeen() {},
  }
  let filterListing = names => names
  let rewriteListing = (_address, body) => body
  let beforeCommit = async () => {}
  let beforeRequest = async () => {}
  let onDestroy = () => {}
  let overrideStatus = () => undefined
  let afterTask = async () => {}
  const resource = (address, collection) => '<d:response><d:href>' + new URL(address).pathname +
    '</d:href><d:propstat><d:prop><d:resourcetype>' + (collection ? '<d:collection/>' : '') +
    '</d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>'
  const http = { HttpDataType: { ARRAY_BUFFER: 2 }, createHttp: () => {
    const listeners = new Map()
    const request = {
    on(name, listener) { listeners.set(name, listener) },
    off(name, listener) { if (listeners.get(name) === listener) listeners.delete(name) },
    async requestInStream(address, options) {
      const result = await this.request(address, options)
      listeners.get('headersReceive')?.(result.header)
      if (result.result.byteLength > 0) listeners.get('dataReceive')?.(result.result)
      listeners.get('dataEnd')?.()
      return result.responseCode
    },
    async request(address, options) {
      const method = options.customMethod
      trace.push({ method, address, body: options.extraData, headers: clone(options.header) })
      await beforeRequest(method, address)
      assert.equal(options.usingCache, false)
      assert.equal(options.maxRedirects, 0)
      const forced = overrideStatus(method, address)
      if (forced !== undefined) return typeof forced === 'number' ? response(forced) : forced
      if (method === 'PROPFIND') {
        if (!directories.has(address)) return response(404)
        const names = options.header.Depth === '0' ? [] : filterListing([...files.keys(), ...directories]
          .filter(name => name.startsWith(address) && name !== address &&
            !name.slice(address.length).replace(/\/$/, '').includes('/')).map(name => name.slice(address.length)))
        const body = rewriteListing(address, '<d:multistatus xmlns:d="DAV:">' + resource(address, true) +
          names.map(name => resource(address + name, directories.has(address + name))).join('') + '</d:multistatus>')
        if (Buffer.byteLength(body) > options.maxLimit) throw Object.assign(new Error('response too large'), { code: 2300023 })
        return response(207, body)
      }
      if (method === 'MKCOL') { directories.add(address); return response(201) }
      if (method === 'GET') return files.has(address) ? response(200, files.get(address)) : response(404)
      if (method === 'DELETE') {
        if (directories.has(address)) {
          for (const name of [...files.keys()]) if (name.startsWith(address)) files.delete(name)
          for (const name of [...directories]) if (name.startsWith(address)) directories.delete(name)
        } else files.delete(address)
        return response(204)
      }
      if (method === 'PUT') {
        const isCommit = journal.SYNC_COMMIT_NAME.test(address.slice(root.length)) ||
          ((address.startsWith(writerRoot) || address.startsWith(writerRootV4)) &&
            /\/[0-9]{16}-[0-9a-f]{64}(?:-[0-9a-f-]{36})?\.json$/.test(address))
        if (isCommit) await beforeCommit(address, options.extraData)
        const failure = isCommit ? faults.shift() : undefined
        if (failure === 'before-accept') throw Object.assign(new Error('offline'), { code: 2300007 })
        // Intentionally no ETag or conditional-header enforcement: this models the reported server.
        files.set(address, options.extraData)
        if (failure === 'lost-response') throw Object.assign(new Error('reply lost'), { code: 2300007 })
        return response(201)
      }
      throw new Error('Unexpected method ' + method)
    },
    destroy() { onDestroy() },
    }
    return request
  } }
  const arkts = { taskpool: { execute: async (fn, ...args) => {
    const result = fn(...args)
    await afterTask()
    return result
  } },
    url: { URL: { parseURL: text => new URL(text) } }, util: {
      generateRandomUUID: randomUUID,
      Base64Helper: class { encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64') } },
      TextDecoder: { create: (encoding = 'utf-8', options = { fatal: true }) => {
        const decoder = new TextDecoder(encoding, options)
        return { decodeToString: (bytes, opts) => decoder.decode(bytes, opts) }
      } },
    } }
  const stream = compile('DeviceSyncHttpStream', { '@kit.NetworkKit': { http }, '@kit.ArkTS': arkts })
  const packs = compile('DeviceSyncObjectPack', { '@kit.ArkTS': arkts,
    './DeviceSyncFacts': facts, './DeviceSyncWire': wire })
  const codec = compile('DeviceSyncLegacyArchiveCodec', { './DeviceSyncFacts': facts, './DeviceSyncWire': wire })
  const legacyArchive = compile('DeviceSyncLegacyArchive', { '@kit.ArkTS': arkts, './DeviceSyncFacts': facts,
    './DeviceSyncWire': wire, './DeviceSyncLegacyArchiveCodec': codec })
  const legacyAdapter = compile('DeviceSyncLegacyArchiveAdapter', { '@kit.ArkTS': arkts, './DeviceSyncFacts': facts,
    './DeviceSyncLegacyArchive': legacyArchive, './DeviceSyncLegacyArchiveCodec': codec })
  const publicationCodec = compile('DeviceSyncPublicationPackCodec', { './DeviceSyncFacts': facts, './DeviceSyncWire': wire })
  const publicationPack = compile('DeviceSyncPublicationPack', { '@kit.ArkTS': arkts, './DeviceSyncWire': wire,
    './DeviceSyncPublicationPackCodec': publicationCodec })
  const compaction = compile('DeviceSyncPackCompaction', { '@kit.ArkTS': arkts, './DeviceSyncWire': wire,
    './DeviceSyncFacts': facts, './DeviceSyncObjectPack': packs, './DeviceSyncPublicationPackCodec': publicationCodec })
  const genericCompaction = compile('DeviceSyncGenericPackCompaction', { '@kit.ArkTS': arkts, './DeviceSyncWire': wire,
    './DeviceSyncFacts': facts, './DeviceSyncObjectPack': packs, './DeviceSyncPublicationPackCodec': publicationCodec,
    './DeviceSyncPackCompaction': compaction })
  const { DeviceSyncWebDav, canonicalSyncDirectory } = compile('DeviceSyncWebDav', {
    './DeviceSyncWire': wire, './DeviceSyncJournal': journal, '../remote/WebDavClient': xml,
    './DeviceSyncData': data, './DeviceSyncFacts': facts,
    './DeviceSyncHttpStream': stream, './DeviceSyncObjectPack': packs,
    './DeviceSyncLegacyArchive': legacyArchive, './DeviceSyncLegacyArchiveAdapter': legacyAdapter,
    './DeviceSyncMetrics': uptime === undefined ? metrics : { ...metrics, syncMetricUptime: uptime },
    './DeviceSyncPublicationPack': publicationPack, './DeviceSyncPublicationPackCodec': publicationCodec,
    './DeviceSyncPackCompaction': compaction,
    './DeviceSyncGenericPackCompaction': genericCompaction,
    '@kit.NetworkKit': { http },
    '@kit.ArkTS': arkts,
  }, { setTimeout: (fn, ms) => setTimeout(fn, ms === 30000 ? 1 : ms) })
  function seedObject(object, base = root) { files.set(base + wire.syncShardPath(object.ref), object.body) }
  function seedCommit(manifest, parents = []) {
    const body = journal.syncCommitBody(manifest, parents)
    const name = journal.syncCommitName(body)
    files.set(root + name, body)
    return name
  }
  // Keep the older publication fixtures exercising their protocol. The
  // shared migration test below enters through the production transport.
  class LegacyWriterWebDav extends DeviceSyncWebDav {
    async readSyncState(guard, requiredTag = '') { return this.readManifest(guard, requiredTag) }
  }
  class V2WebDav extends LegacyWriterWebDav {
    constructor(draft, witnesses, space) { super(draft, witnesses, space) }
  }
  return { draft, root, sharedRoot, writerRoot, writerRootV4, legacy, files, directories, trace, faults, pendingPort,
    writerObject: (writer, ref) => {
      const prefix = writerRootV4 + writer + '/objects/' + wire.syncShardPath(ref).slice(0, -5)
      return [...files.keys()].find(name => name.startsWith(prefix + '-')) ?? prefix + '.json'
    },
    DeviceSyncWebDav: V2WebDav, WriterWebDav: LegacyWriterWebDav, SharedWebDav: DeviceSyncWebDav,
    canonicalSyncDirectory, seedObject, seedCommit,
    provider: witnesses => new DeviceSyncWebDav(draft, witnesses),
    listing: filter => { filterListing = filter }, listingBody: filter => { rewriteListing = filter },
    onTask: hook => { afterTask = hook },
    onCommit: hook => { beforeCommit = hook },
    onRequest: hook => { beforeRequest = hook }, onDestroy: hook => { onDestroy = hook },
    responseStatus: hook => { overrideStatus = hook } }
}

test('a percent-encoded dot in a user-selected WebDAV folder remains usable', () => {
  const { canonicalSyncDirectory } = transportFixture()
  assert.equal(canonicalSyncDirectory('http://example.test/books%2Earchive/'), 'http://example.test/books%2Earchive')
})

test('a sync directory listing larger than one shard can still discover writer data', async () => {
  const f = transportFixture()
  const writer = new f.WriterWebDav(f.draft, [], undefined, A)
  const value = dataset('reader-settings-records', pageNumber, A, 'true')
  for (const object of value.objects) await writer.storeObject(object, noop)
  await writer.publish(manifest(writer.spaceId(), [value.ref]), '', noop, noop, ['reader-settings-records'])
  for (let i = 0; i < 5000; i++) {
    f.files.set(f.writerRoot + 'object-1-' + i.toString(16).padStart(64, '0') + '.json', '{}')
  }
  const result = await new f.WriterWebDav(f.draft, [], undefined, B).readManifest(noop)
  assert.equal(result.manifest.datasets[0].id, 'reader-settings-records')
})

function dataset(group, key, replica, value) {
  return wire.buildSyncDataset(group,
    [edit(facts.emptySyncFact(key), dot(replica, 1), 'set', value)], 1, undefined, data.syncBucketKey)
}
function manifest(space, datasets, revision = 1) {
  return { ...wire.newSyncManifest(space), revision, datasets, previous: [] }
}
const pageNumber = data.syncKey(['global', 'page-number'])
const animation = data.syncKey(['global', 'animation'])

function multipleReaderShards() {
  const rows = Array.from({ length: 40 }, (_, i) => {
    const key = data.syncKey(['book-mode', 'org.example.source', 'work-' + i])
    return edit(facts.emptySyncFact(key), dot(A, i + 1), 'set',
      JSON.stringify({ direction: 'right_to_left', mode: 'single_page' }))
  })
  const dataset = wire.buildSyncDataset('reader-settings-records', rows, 1, undefined, data.syncBucketKey)
  assert.ok(dataset.objects.length >= 8)
  return { rows, dataset, bodies: new Map(dataset.objects.map(object => [wire.syncShardPath(object.ref), object.body])) }
}

test('immutable shards load concurrently within a fixed bound and retain all facts', async () => {
  const { rows, dataset, bodies } = multipleReaderShards()
  const engine = engineFixture().replica(B).engine
  let active = 0, maximum = 0
  const provider = { cacheScope: () => 'scope', async prefetchPublicationObjects() { return new Map() }, async prefetchLegacyObjects() { return new Map() }, async readObject(ref, guard) {
    guard()
    active++
    maximum = Math.max(maximum, active)
    await new Promise(resolve => setTimeout(resolve, 5))
    active--
    guard()
    return bodies.get(wire.syncShardPath(ref))
  } }
  const loaded = await engine.loadDataset(provider, dataset.ref, noop, 'reader-settings')
  assert.ok(maximum > 1 && maximum <= 4)
  assert.deepEqual(loaded.map(row => row.key).sort(), rows.map(row => row.key).sort())
  assert.equal(active, 0)
})

test('a failed or cancelled shard waits for the active batch before returning', async () => {
  const { dataset, bodies } = multipleReaderShards()
  for (const cancel of [false, true]) {
    const engine = engineFixture().replica(B).engine
    let release, entered
    const resumed = new Promise(resolve => { release = resolve })
    const started = new Promise(resolve => { entered = resolve })
    let count = 0, active = 0, returned = false, allowed = true
    const guard = () => { if (!allowed) throw new Error('sync_connection_changed') }
    const provider = { cacheScope: () => 'scope', async prefetchPublicationObjects() { return new Map() }, async prefetchLegacyObjects() { return new Map() }, async readObject(ref, check) {
      check()
      const index = count++
      active++
      if (count === 4) entered()
      try {
        if (!cancel && index === 0) throw new Error('sync_shard_damaged')
        await resumed
        check()
        return bodies.get(wire.syncShardPath(ref))
      } finally { active-- }
    } }
    const operation = engine.loadDataset(provider, dataset.ref, guard, 'reader-settings')
      .finally(() => { returned = true })
    const rejected = assert.rejects(operation, cancel ? /sync_connection_changed/ : /sync_shard_damaged/)
    await started
    await new Promise(resolve => setTimeout(resolve, 0))
    assert.equal(returned, false)
    if (cancel) allowed = false
    release()
    await rejected
    assert.equal(active, 0)
    assert.equal(count, 4)
  }
})

test('duplicate facts across loaded shards remain an error', async () => {
  const { dataset, bodies } = multipleReaderShards()
  const ref = dataset.ref.shards[0]
  const first = JSON.parse(bodies.get(wire.syncShardPath(ref)))
  const key = first.facts[0].key
  const body = JSON.stringify({ dataset: first.dataset, schema: first.schema, facts: [first.facts[0]] })
  const overlap = { ...ref, bucket: ref.bucket + '-' + wire.syncDigest(key).charAt(0),
    hash: wire.syncDigest(body), bytes: Buffer.byteLength(body) }
  bodies.set(wire.syncShardPath(overlap), body)
  const duplicate = { ...dataset.ref, shards: dataset.ref.shards.concat(overlap) }
  wire.checkedSyncDatasets([duplicate], 1)
  const engine = engineFixture().replica(B).engine
  const provider = { cacheScope: () => 'scope', async prefetchPublicationObjects() { return new Map() }, async prefetchLegacyObjects() { return new Map() }, async readObject(item) { return bodies.get(wire.syncShardPath(item)) } }
  await assert.rejects(engine.loadDataset(provider, duplicate, noop, 'reader-settings'), /sync_duplicate_fact/)
})

test('a failed shard can be retried, then a repeat uses the verified cache', async () => {
  const { rows, dataset, bodies } = multipleReaderShards()
  const engine = engineFixture().replica(B).engine
  const failedPath = wire.syncShardPath(dataset.ref.shards[1])
  let fail = true, reads = 0, active = 0
  const provider = { cacheScope: () => 'scope', async prefetchPublicationObjects() { return new Map() }, async prefetchLegacyObjects() { return new Map() }, async readObject(ref) {
    reads++
    active++
    try {
      await new Promise(resolve => setTimeout(resolve, 1))
      if (fail && wire.syncShardPath(ref) === failedPath) throw new Error('sync_shard_damaged')
      return bodies.get(wire.syncShardPath(ref))
    } finally { active-- }
  } }
  await assert.rejects(engine.loadDataset(provider, dataset.ref, noop, 'reader-settings'), /sync_shard_damaged/)
  assert.equal(active, 0)
  fail = false
  const loaded = await engine.loadDataset(provider, dataset.ref, noop, 'reader-settings')
  assert.deepEqual(loaded.map(row => row.key).sort(), rows.map(row => row.key).sort())
  const afterRecovery = reads
  const repeated = await engine.loadDataset(provider, dataset.ref, noop, 'reader-settings')
  assert.deepEqual(repeated, loaded)
  assert.equal(reads, afterRecovery)
})

test('a v4 receipt advances only its writer while retaining old and other writer witnesses', () => {
  const engine = engineFixture().replica(A).engine
  const one = `${A}/00000000000000/0000000000000001-${'1'.repeat(64)}.json`
  const other = `v4/${B}/00000000000000/0000000000000001-${'2'.repeat(64)}.json`
  const before = `v4/${A}/00000000000000/0000000000000001-${'3'.repeat(64)}.json`
  const after = `v4/${A}/00000000000000/0000000000000002-${'4'.repeat(64)}.json`
  assert.deepEqual(engine.receiptFrontier([one, other, before], { writer: true, frontier: [after] }),
    [one, other, after].sort())
})

async function readingDevice(fixture, id, installed, withShelf = false, afterReaderStage = async () => {}, database) {
  const filesDir = '/' + id
  const files = new Map()
  const rdb = require('./user_data_rdb_fixture.cjs').createRdbPort()
  test.after(() => rdb.close())
  const rdbModules = new Map()
  const arkts = { util: { generateRandomUUID: () => randomUUID() },
    taskpool: { execute: async (fn, ...args) => fn(...structuredClone(args)) } }
  function dbLoad(name) {
    if (rdbModules.has(name)) return rdbModules.get(name)
    const exports = {}; rdbModules.set(name, exports)
    const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets', name + '.ets'), 'utf8')
    const js = transpile(source)
    new Function('require', 'exports', js)(key => {
      if (key === '@kit.ArkData') return { relationalStore: rdb.relationalStore }
      if (key === '@kit.ArkTS') return arkts
      if (key === '@kit.BasicServicesKit') return { deviceInfo: {
        deviceType: id === A ? 'phone' : 'tablet',
        marketName: id === A ? 'HUAWEI Pura 80 Pro' : 'HUAWEI MatePad Mini 悦读版',
      } }
      if (key === './DeviceSyncWire') return wire
      if (key === './DeviceSyncData') return data
      if (key === '../model/SourceLibraryComic') return sourceComic
      if (key === '../deviceSync/DeviceSyncSignals' && name === 'model/FootprintStore') return signals
      if (key === './BackupRestoreActivity' && name === 'model/FootprintStore') return backup
      if (key === '@kit.PerformanceAnalysisKit') return { hiTraceMeter: { startTrace: noop, finishTrace: noop } }
      if (key.startsWith('@kit.')) return {}
      if (key === '../deviceSync/DeviceSyncData') return data
      if (key.startsWith('.')) return dbLoad(path.posix.normalize(path.posix.join(path.posix.dirname(name), key)))
      throw Error('Unexpected database import ' + key)
    }, exports)
    return exports
  }
  const databaseApi = dbLoad('model/UserDataDatabase')
  const readerDatabase = dbLoad('model/ReaderRdbStorage')
  const shelfDatabase = dbLoad('model/LibraryRdbStorage')
  const identities = new Map()
  let serial = 0
  const fileIo = { OpenMode: { WRITE_ONLY: 1, CREATE: 2, TRUNC: 4 },
    statSync: name => {
      const body = files.get(name)
      if (identities.get(name)?.body !== body) identities.set(name, { body, ino: ++serial })
      return { ino: identities.get(name).ino, size: Buffer.byteLength(body), mtime: 0, ctime: 0 }
    },
    openSync: fd => (files.set(fd, ''), { fd }), writeSync: (fd, body) => files.set(fd, body),
    fsyncSync: noop, closeSync: noop, renameSync: (from, to) => {
      assert.ok(files.has(from))
      files.set(to, files.get(from))
      files.delete(from)
    }, access: async file => files.has(file), readText: async file => files.get(file),
    accessSync: file => files.has(file), readTextSync: file => files.get(file),
    unlinkSync: file => files.delete(file) }
  let beforeWrite = noop
  const writeAppTextFile = (file, content) => {
    beforeWrite(file, content)
    files.set(file, content)
  }
  const nativeFs = { fileIo }
  const bookmarkFiles = compile('../model/PageBookmarkFiles', { '@kit.CoreFileKit': nativeFs })
  rdbModules.set('model/PageBookmarkFiles', bookmarkFiles)
  const signals = compile('DeviceSyncSignals')
  const backup = compile('../model/BackupRestoreActivity')
  const comics = compile('../model/ComicModels')
  const localFolderContract = compile('../model/LocalLibraryFolderContract', {
    '@kit.ArkTS': { util: { generateRandomUUID: randomUUID } },
    '../import/ImageSortUtils': imageSortUtils,
    './ComicModels': comics,
    './LocalLibraryMetadataService': localLibraryMetadata,
  })
  const registry = { getInstalledSourcePackage: source => installed.get(source) }
  const sessions = compile('../model/ReaderSessionStore', {
    './ChapterOrderLocalStore': localOrderPort,
    '@kit.CoreFileKit': nativeFs,
    '@kit.PerformanceAnalysisKit': { hiTraceMeter: { startTrace: noop, finishTrace: noop } },
    '@kit.ArkTS': { taskpool: { execute: async (worker, ...args) => {
      const staged = worker(...structuredClone(args))
      await afterReaderStage()
      return staged
    } } },
    './AppFileTextPersistence': { writeAppTextFile },
    './BackupRestoreActivity': backup, '../deviceSync/DeviceSyncSignals': signals, './ComicModels': comics,
    '../deviceSync/DeviceSyncMetrics': metrics,
    './SourceTextOverlay': {}, './SourceRequiredImageDecode': {}, './SourceTextPageDescriptor': {},
    '../sourceRuntime/SourceRuntimeRegistry': { sourceChapterOrderFor: id => installed.get(id)?.chapterOrder },
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn: noop, info: noop, exception: noop } },
    './ReaderChapterSequence': {}, '../i18n/AppStrings': {}, './RemoteReaderSession': dbLoad('model/RemoteReaderSession'),
    './ChapterReadStateStore': {},
    './ChapterListPreferencesStore': { chapterReadingSortFor: () => undefined },
    './ReaderRdbStorage': readerDatabase, './UserDataDatabase': databaseApi,
  })
  files.set(filesDir + '/' + sessions.READER_PROGRESS_PERSISTENCE_FILE_NAME, JSON.stringify({ schemaVersion: 4,
    progress: [], sourceHistory: [], chapters: [],
  }))
  const strings = { AppStrings: { get: key => key } }
  const sourceComic = compile('../model/SourceLibraryComic', { './ComicModels': comics, '../i18n/AppStrings': strings })
  const smart = compile('../model/LibrarySmartCategory', { './ComicModels': comics, '../i18n/AppStrings': strings })
  const stores = compile('../model/LibraryStore', { './ComicModels': comics, './ReaderSessionStore': sessions,
    './LibraryTitleSort': compile('../model/LibraryTitleSort', {}),
    './LibrarySmartCategory': smart, '../i18n/AppStrings': strings, '@kit.ArkTS': { util: { generateRandomUUID: randomUUID } } })
  const persistence = compile('../model/LibraryPersistence', {
    './PageBookmarkFiles': bookmarkFiles,
    '@kit.ArkTS': arkts,
    './ComicModels': comics, './LibraryStore': stores, './LibrarySmartCategory': smart, '@kit.CoreFileKit': nativeFs,
    './AppFileTextPersistence': { writeAppTextFile }, '../deviceSync/DeviceSyncSignals': signals,
    '../deviceSync/DeviceSyncData': data, '../deviceSync/DeviceSyncFacts': facts,
    './BackupRestoreActivity': backup, '../i18n/AppStrings': strings, './SourceTextOverlay': {},
    './SourceRequiredImageDecode': {}, './SourceChapterMetadata': {}, './SourceLibraryComic': sourceComic,
    './SourceTextPageDescriptor': {},
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { debug: noop, info: noop, exception: noop } },
    './LocalLibraryMetadataService': localLibraryMetadata, './LocalLibraryFolderContract': localFolderContract,
    './LocalLibraryRescanService': {}, './LibraryRdbStorage': shelfDatabase, './UserDataDatabase': databaseApi,
  })
  const stageSnapshot = sessions.AppFilesReaderSessionPersistenceAdapter.prototype.saveSnapshotAsync
  sessions.AppFilesReaderSessionPersistenceAdapter.prototype.saveSnapshotAsync = async function (...args) {
    const token = await stageSnapshot.apply(this, args)
    await afterReaderStage()
    return token
  }
  const context = { filesDir }
  await persistence.prepareLiveLibraryStorage(context, true)
  await sessions.prepareLiveReaderStorage(context, true)
  const backupExport = compile('../model/BusinessBackupExport', {
    './PageBookmarkRows': dbLoad('model/PageBookmarkRows'), './PageBookmarkFiles': bookmarkFiles,
    './LibraryPersistence': persistence, './ReaderSessionStore': sessions,
    '../deviceSync/DeviceSyncData': data, '../deviceSync/DeviceSyncFacts': facts,
    './UserDataDatabase': databaseApi, './UserKeyedRecords': dbLoad('model/UserKeyedRecords'),
    './LocalDataRows': dbLoad('model/LocalDataRows'), './FootprintScope': dbLoad('model/FootprintScope'),
    './FootprintTimeline': dbLoad('model/FootprintTimeline'),
  })
  const shelfApply = compile('DeviceSyncShelfApply', {
    '@kit.PerformanceAnalysisKit': { hiTraceMeter: { traceByValue() {} } },
    '../model/LibraryPersistence': persistence, '../model/ComicModels': comics, '../model/SourceLibraryComic': sourceComic,
    './DeviceSyncFacts': facts, './DeviceSyncData': data, './DeviceSyncWire': wire,
  })
  const readingSnapshot = compile('DeviceSyncReadingSnapshot', {
    './DeviceSyncSignals': signals,
    '../model/LibraryPersistence': persistence, '../model/ReaderSessionStore': sessions,
    '../model/SourceLibraryComic': sourceComic, './DeviceSyncData': data, './DeviceSyncShelfApply': shelfApply,
    './DeviceSyncWire': wire, './DeviceSyncStorage': { DATABASE_READING_REVISION_PREFIX: 'reading-rdb:' },
  })
  const forbiddenSnapshot = () => { throw new Error('unexpected_full_snapshot') }
  let journalStorage
  const journals = () => journalStorage ??= compile('DeviceSyncStorage', {
    '@kit.CoreFileKit': nativeFs, '@kit.AssetStoreKit': {},
    '@kit.ArkTS': { util: { generateRandomUUID: randomUUID },
      taskpool: { execute: async (fn, ...args) => fn(...structuredClone(args)) } },
    '../model/AppFileTextPersistence': { writeAppTextFile },
    './DeviceSyncFacts': facts, './DeviceSyncWire': wire, './DeviceSyncWebDav': {},
  })
  const projection = compile('DeviceSyncProjection', {
    '@kit.ArkTS': { collections: { Set } }, './DeviceSyncData': data,
  })
  const { KomaDeviceSyncOwners } = compile('DeviceSyncOwners', {
    './DeviceSyncProjection': projection,
    '@kit.PerformanceAnalysisKit': { hiTraceMeter: { traceByValue() {} } },
    '@kit.CoreFileKit': nativeFs, '@kit.ArkTS': {
      collections: { Set },
      util: { generateRandomUUID: randomUUID },
      taskpool: { execute: async (fn, ...args) => fn(...args) },
    },
    '../model/AppFileTextPersistence': { writeAppTextFile }, '../model/BackupRestoreActivity': backup,
    '../model/LibraryPersistence': database === undefined ? persistence : { ...persistence,
      usesLibraryDatabase: () => true, readLibraryBackupDocument: forbiddenSnapshot, liveReadingMetadata: () => database.works,
      liveLibraryWriteRevision: database.shelfRevision, writeLiveLibrarySyncEdits: database.writeShelfEdits,
    },
    '../model/UserDataSnapshot': { readShelfSyncDatabaseInput: async () => {
        if (database?.readShelfSnapshot) {
          const raw = await database.readShelfSnapshot(context, 'shelf-sync')
          const library = raw === undefined ? undefined : JSON.parse(raw)
          return { library, revision: shelfApply.shelfRowsRevision(library) }
        }
        const library = persistence.readLiveShelfSync(filesDir)
        return { library, revision: shelfApply.shelfRowsRevision(library) }
      },
      readShelfWorksForRecovery: database?.readShelfWorksForRecovery ?? (async (_context, ids) => {
        const storage = new shelfDatabase.LibraryRdbStorage(await databaseApi.openUserDataDatabase(context))
        return ids.map(id => storage.readWork(id))
      }),
      readReadingSyncDatabaseInput: async () => database?.works ? structuredClone({ works: database.works, reading: database.reading })
        : { works: persistence.liveReadingMetadata(filesDir), reading: new readerDatabase.ReaderRdbStorage(await databaseApi.openUserDataDatabase(context)).readForSync() },
    },
    '../model/ReaderSessionStore': database?.readEdits === undefined ? sessions : { ...sessions,
      usesReaderDatabase: () => true, readReaderBackupDocument: forbiddenSnapshot,
      prepareLiveReadingEdits: (context, scope) => {
        const read = () => database.readEdits(context.filesDir, scope)
        const before = read()
        return { before, current: () => JSON.stringify(read()) === JSON.stringify(before) }
      },
      writeLiveReadingEdits: database.writeEdits,
    },
    '../model/ReaderPreferencesStore': {}, '../model/ComicModels': comics,
    '../model/SearchHistoryStore': {}, '../model/SourceLibraryComic': sourceComic,
    './DeviceSyncSearchSnapshot': {},
    './DeviceSyncFootprints': { footprintSyncSnapshot: (...args) => dbLoad('deviceSync/DeviceSyncFootprints').footprintSyncSnapshot(...args),
      footprintSyncChanges: (...args) => dbLoad('deviceSync/DeviceSyncFootprints').footprintSyncChanges(...args),
      applyFootprintChanges: (...args) => dbLoad('deviceSync/DeviceSyncFootprints').applyFootprintChanges(...args) },
    '../sourceRuntime/SourceIndexService': {}, '../sourceRuntime/SourceIndexMetadata': {},
    './DeviceSyncFacts': facts, './DeviceSyncData': data, './DeviceSyncSignals': signals, './DeviceSyncWire': wire,
    './DeviceSyncShelfApply': shelfApply, './DeviceSyncReadingSnapshot': readingSnapshot, './DeviceSyncPlanner': planner,
    './DeviceSyncMetrics': metrics,
    './DeviceSyncStorage': { DATABASE_READING_REVISION_PREFIX: 'reading-rdb:',
      prepareSyncOwnerJournal: (...args) => journals().prepareSyncOwnerJournal(...args),
      writeSyncParts: (...args) => journals().writeSyncParts(...args),
      syncArchiveGroups: async archive => archive?.groups ?? [],
      prepareSyncGroup: async () => {}, syncGroupFacts: group => group?.facts ?? [] },
  })
  let owner
  const replica = fixture.replica(id, [], store => { owner = new KomaDeviceSyncOwners(context, store); return owner })
  const runtime = runtimeFixture({ './DeviceSyncSignals': signals, '../model/ReaderSessionStore': sessions,
    '../sourceRuntime/SourceRuntimeAppRegistry': registry, '@kit.ArkTS': { util: { generateRandomUUID: randomUUID } } })
  Object.assign(runtime, { context, owners: owner, engine: replica.engine, storage: replica.store })
  signals.connectDeviceSyncReadingCapture(rows => runtime.stagePositions(rows), capture => owner.readingAcknowledged(capture),
    rows => runtime.stageReaderActions(rows), capture => owner.readingActionAcknowledged(capture),
    () => owner.readingActionScope(), hasCaptures => owner.prepareReadingReceipts(hasCaptures))
  const reader = sessions.appReaderSessionStore(filesDir)
  const coldReader = () => new sessions.PersistentReaderSessionStore(new sessions.AppFilesReaderSessionPersistenceAdapter(filesDir))
  const coldShelf = () => {
    const shelf = new stores.InMemoryLibraryStore()
    const service = new persistence.LibraryStorePersistenceService(shelf, new persistence.AppFilesLibraryStorePersistenceAdapter(filesDir))
    service.restore()
    return { shelf, service }
  }
  if (withShelf) {
    signals.connectDeviceSyncOwnerEdits(actions => runtime.recordLibrary(actions), noop, noop,
      () => replica.engine.groupScope('shelf') ? replica.engine.active()?.space : undefined)
  }
  return { ...replica, runtime, reader, coldReader, coldShelf, persistence, backupExport, backupExportReader: () => sessions.readReaderBackupDocument(filesDir), owner, files, filesDir, rdb,
    footprints: () => new (dbLoad('model/FootprintStore').FootprintStore)(context),
    onWrite: handler => { beforeWrite = handler } }
}

test('footprints keep real device visits, count overlapping time once and sync only confirmed removals', async () => {
  const transport = transportFixture()
  const fixture = engineFixture(transport.SharedWebDav)
  const a = await readingDevice(fixture, A, new Map())
  const b = await readingDevice(fixture, B, new Map())
  const phone = a.footprints(), tablet = b.footprints()
  const work = { comicId: 'demo:12', sourceId: 'demo', mangaId: '12', title: 'Series', sourceName: 'Demo',
    coverUri: 'https://example.test/cover?token=secret' }
  const local = { ...work, comicId: 'local-book', sourceId: '', mangaId: '', title: 'Offline', coverUri: 'file://cover' }
  const privateWork = { comicId: 'suwayomi:s:manga:12', sourceId: 'private:suwayomi', mangaId: '{}',
    title: 'Only here', sourceName: 'Suwayomi', coverUri: '' }
  const start = new Date(2026, 11, 5, 13).getTime()
  const visit = randomUUID()
  await phone.record(work, visit, start, start, '')
  assert.equal((await phone.load()).page.days[0].duration, 0)
  assert.equal(a.coldReader().getProgress(work.comicId), undefined)
  await phone.record(work, visit, start + 1000, start + 5000, '1')
  await phone.record(work, visit, start + 6000, start + 8000, '2')
  await phone.record(local, randomUUID(), start + 9000, start + 9000, '')
  await phone.record(privateWork, randomUUID(), start + 9500, start + 9500, '')
  await tablet.record(work, randomUUID(), start + 3000, start + 7000, '4')
  for (const device of [a, b]) {
    await device.engine.testConnection(transport.draft)
    await device.engine.confirm((await device.engine.prepare(transport.draft, ['footprints'])).token, [])
  }
  await a.engine.syncNow()
  await b.engine.syncNow()
  for (const db of [phone, tablet]) {
    const day = (await db.load('demo')).page.days[0]
    assert.deepEqual(day.visits.map(row => row.duration), [6000, 4000])
    assert.deepEqual(day.visits.map(row => [row.event.form, row.event.marketName]),
      [['phone', 'HUAWEI Pura 80 Pro'], ['tablet', 'HUAWEI MatePad Mini 悦读版']])
    assert.equal(day.duration, 7000)
    assert.equal(day.books, 1)
    assert.ok(day.visits.every(row => row.concurrent))
  }
  assert.equal((await tablet.load('')).page.days.length, 0)
  assert.equal((await tablet.load(privateWork.sourceId)).page.days.length, 0)
  assert.equal((await phone.load(privateWork.sourceId)).page.days[0].visits[0].event.comicId, privateWork.comicId)
  assert.equal((await tablet.load('demo')).page.days[0].visits[0].event.coverUri, '')
  await phone.setPaused(true)
  await a.footprints().record(work, randomUUID(), start, start, '')
  assert.equal((await phone.keys('demo')).length, 4)
  await phone.setPaused(false)
  const ids = await phone.keys('demo')
  await tablet.record(work, randomUUID(), start + 11000, start + 11000, '')
  await b.engine.syncNow()
  await phone.remove(ids)
  await a.engine.syncNow()
  await b.engine.syncNow()
  assert.deepEqual(await tablet.keys(), await phone.keys('demo'))
  assert.equal((await tablet.keys()).length, 1)
  assert.equal((await phone.keys('')).length, 1)
  assert.equal(b.coldReader().listReadingSessions().length, 0)
})

test('a failed private reader turn preserves both the previous page and the return target until retry', async () => {
  const { reader, coldReader, rdb } = await readingDevice(engineFixture(), A, new Map())
  const comicId = 'kavita:s:series:12'
  const observe = n => {
    const chapterId = 'kavita:s:chapter:' + n
    reader.saveProgress({ comicId, chapterId, pageIndex: n, totalPages: 10, updatedAt: 1000 + n,
      progressRatio: (n + 1) / 10, completed: false }, 'Chapter ' + n,
      { kind: 'kavita', comicId, chapterId, serverId: 's', resourceId: '12', libraryId: 9, title: 'Series' })
  }
  const check = n => {
    const cold = coldReader()
    const chapterId = 'kavita:s:chapter:' + n
    assert.equal(cold.getProgress(comicId).chapterId, chapterId)
    assert.equal(cold.getRemoteHistory(comicId).chapterId, chapterId)
    assert.equal(cold.getRemoteHistory(comicId).libraryId, 9)
  }
  observe(1)
  assert.ok(reader.flush())
  rdb.failNextCommit()
  observe(2)
  assert.equal(reader.flush(), false)
  check(1)
  assert.ok(reader.flush())
  check(2)
})

test('footprints suppress rapid detail reopens without losing a new reading visit or a previous day', async () => {
  const device = await readingDevice(engineFixture(), A, new Map())
  const log = device.footprints()
  const work = { comicId: 'demo:12', sourceId: 'demo', mangaId: '12', title: 'Series', sourceName: 'Demo', coverUri: '' }
  const other = { ...work, comicId: 'demo:23', mangaId: '23' }
  const now = new Date(2026, 11, 16, 0, 0, 10).getTime()
  const browse = (book, delta, visit = randomUUID()) =>
    log.record(book, visit, now + delta, now + delta, '')
  await browse(work, -20000)
  await browse(work, 0)
  await browse(other, 3000)
  const reopened = randomUUID()
  await browse(work, 9000, reopened)
  await browse(work, 49999) // 00:00:59.999
  assert.equal((await log.keys()).length, 3)
  let days = (await log.load()).page.days
  assert.deepEqual(days.map(day => day.visits.length), [2, 1])
  assert.equal(days[0].visits[0].event.comicId, other.comicId)
  // 00:01 is a distinct displayed minute, even a millisecond after 00:00:59.999.
  await browse(work, 50000)
  const newest = (await log.load()).page.days[0].visits[0]
  assert.equal(newest.first, now + 50000)
  await log.record(work, reopened, now + 51000, now + 55000, '3')
  days = (await log.load()).page.days
  assert.deepEqual(days[0].visits.map(v => v.duration), [4000, 0, 0, 0])
  assert.equal(days[1].visits[0].first, now - 20000)
  await log.remove(newest.ids)
  assert.equal((await log.load()).page.days[0].duration, 4000)
})

test('footprints respect current privacy, keep progress independent and erase only with explicit trace removal', async () => {
  const d = await readingDevice(engineFixture(), A, new Map(), true)
  const log = d.footprints()
  const { shelf, service } = d.coldShelf()
  const source = 'org.example.books', title = 'testing'
  const category = d.persistence.createCustomCategoryAndPersistLibraryStore(shelf, service, 'Restricted')
  const comic = shelfComic(source, title, [category.id])
  d.persistence.upsertComicAndPersistLibraryStore(shelf, service, comic)
  const work = { comicId: comic.id, sourceId: source, mangaId: title, title, sourceName: 'Example', coverUri: '' }
  const at = new Date(2026, 10, 16, 20).getTime()
  await log.record(work, randomUUID(), at, at, '')
  const first = await log.keys()
  assert.equal(first.length, 1)
  d.persistence.setCustomCategoryPrivacyAndPersistLibraryStore(shelf, service, category.id, true)
  await log.record(work, randomUUID(), at, at + 3000, 'secret')
  assert.deepEqual(await log.keys(), [])
  assert.deepEqual((await log.load()).sources, [])
  await log.remove(first)
  d.persistence.setCustomCategoryPrivacyAndPersistLibraryStore(shelf, service, category.id, false)
  assert.deepEqual(await log.keys(), first, 'private visits were skipped, private work was excluded from pending clear')
  const progress = { comicId: comic.id, chapterId: '1', pageIndex: 3, totalPages: 12, updatedAt: at,
    progressRatio: 1 / 3, completed: false }
  const save = () => {
    d.reader.saveProgress(progress)
    d.reader.saveSourceHistory({ ...work, chapterId: '1' })
    assert.ok(d.reader.flush())
  }
  save()
  await log.remove(first)
  assert.equal(d.coldReader().getChapterProgress(comic.id, '1').pageIndex, 3)
  assert.equal(d.coldReader().getProgress(comic.id).pageIndex, 3)
  await log.record(work, randomUUID(), at, at, '')
  await log.record(work, randomUUID(), at, at + 15000, '1')
  assert.equal((await log.load()).page.days[0].visits.length, 2)
  assert.ok(d.reader.removeHistoryEntries([comic.id]))
  assert.equal((await log.keys()).length, 2)
  save()
  assert.ok(d.reader.removeHistoryEntries([comic.id], false, 'erase'))
  assert.equal(d.coldReader().getChapterProgress(comic.id, '1'), undefined)
  assert.deepEqual(await log.keys(), [])
  const midnight = new Date(2026, 10, 1).getTime()
  await log.record(work, randomUUID(), midnight - 4000, midnight + 7000, '1')
  assert.deepEqual((await log.load()).page.days.map(day => day.duration), [7000, 4000])
})

test('automatic RDB reading projects and receives exact pages without a full shelf or reader snapshot', async () => {
  const source = 'com.example.reader'
  const work = 'book'
  const comicId = source + ':' + work
  const saved = { comicId, chapterId: '66', pageIndex: 4, totalPages: 16,
    progressRatio: 0.25, completed: false, updatedAt: 100 }
  const facts = [{ key: data.syncKey(['position', source, work, '67']), value: JSON.stringify({ page: 6, total: 16, date: 200 }) },
    { key: data.syncKey(['recent', source, work]), value: JSON.stringify({
      chapter: '67', title: 'Test manga', sourceName: 'Test source', chapterTitle: '第67章', date: 200, savedPage: 6,
    }) }]
  let persisted = { progress: [saved], chapters: [], sourceHistory: [], syncPositions: [], syncActions: [] }
  const database = {
    works: [{ comicId, source, work, title: 'Test manga', chapterId: '66', chapterTitle: '第66章' }],
    reading: persisted,
    readEdits: (_directory, scope) => {
      assert.deepEqual(scope, [{ comicId, chapterIds: ['67'] }])
      return structuredClone(persisted)
    },
    writeEdits: (_directory, _scope, next) => { persisted = structuredClone(next) },
  }
  const { owner, reader } = await readingDevice(engineFixture(), A, new Map(), false, async () => {}, database)
  const snapshot = await owner.snapshot('reading', false, undefined, undefined, false)
  const recent = JSON.parse(snapshot.values.find(row => row.key === facts[1].key).value)
  assert.equal(recent.chapter, '66')
  assert.equal(recent.chapterTitle, '第66章')
  assert.equal(recent.savedPage, 4)
  const commit = publish => owner.commit([{ group: 'reading', changes: facts }],
    [{ group: 'reading', revision: snapshot.revision }], async () => ({ check: noop, publish, dispose: async () => {} }))
  await assert.rejects(commit(() => { throw new Error('receipt_interrupted') }), /receipt_interrupted/)
  assert.equal(persisted.progress[0].chapterId, '66')
  await commit(noop)
  assert.equal(persisted.progress[0].chapterId, '67')
  assert.equal(persisted.progress[0].pageIndex, 6)
  assert.equal(reader.getProgress(comicId).chapterId, '67')
  assert.equal(reader.getSourceHistory(comicId).chapterTitle, '第67章')
})

test('automatic reading protects only unacknowledged keys from the active space using receipts at handoff', async () => {
  const source = 'com.example.reader', work = 'book', chapterId = '3'
  const comicId = source + ':' + work
  const position = { id: 'p', space: 'space', source, work, comicId, chapterId, page: 1, total: 4,
    date: 10, complete: true, observedActions: [], positionSeen: [], recentSeen: [], recentCleared: [], readSeen: [] }
  const action = { id: 'a', space: 'space', source, work, chapterId,
    edits: [{ key: 'first', kind: 'set', value: 'v', observed: [] }] }
  const second = { ...action, id: 'b', edits: Array.from({ length: 151 }, (_, i) => ({
    ...action.edits[0], key: 'book-' + (i % 129),
  })) }
  const reading = { progress: [], chapters: [], sourceHistory: [], syncPositions: [position],
    syncActions: [action, second, { ...action, space: 'elsewhere', id: 'x' }] }
  const key = JSON.stringify(['space', comicId, chapterId])
  const database = { works: [], readEdits: () => reading, get reading() {
    store.update(state => {
      state.readingReceipts = [{ key, id: 'older' }, { key: 'history:' + key, id: position.id },
        { key: JSON.stringify(['space', 'a']), id: 'legacy' }]
    })
    return reading
  } }
  const { owner, store } = await readingDevice(engineFixture(), A, new Map(), false, noop, database)
  store.update(state => { state.active = { space: 'space', groups: [], selected: ['reading'] } })
  const result = await owner.snapshot('reading', false, undefined, undefined, false)
  assert.deepEqual(result.protectedKeys, [data.syncKey(['position', source, work, chapterId]),
    data.syncKey(['read', source, work, chapterId]), ...new Set(second.edits.map(edit => edit.key))])
})

test('turns prune only receipted actions across spaces, failed commits and renewed receipts', async () => {
  const { reader, coldReader, store, rdb } = await readingDevice(engineFixture(), A, new Map())
  const actions = Array.from({ length: 600 }, (_, i) => ({
    space: i % 2 ? 'a' : 'b', id: String(i >> 1), source: 's', work: 'book', chapterId: 'c',
    edits: [{ key: 'key' + i, kind: 'set', value: 'v', observed: [{ replica: A, sequence: i + 1 }] }],
  }))
  const receipt = row => ({ key: JSON.stringify([row.space, row.id]), id: 'legacy-payload-id' })
  reader.adapter.activityDatabase().save({ progress: [], chapters: [], sourceHistory: [], syncActions: actions })
  const session = coldReader()
  const turn = pageIndex => session.saveProgress({ comicId: 'book', chapterId: 'c', pageIndex, totalPages: 20,
    progressRatio: pageIndex / 20, completed: false, updatedAt: 300 })
  store.update(state => { state.readingReceipts = [receipt(actions[2]), receipt(actions[6])] })
  turn(1)
  rdb.failNextCommit()
  assert.equal(session.flush(), false)
  assert.deepEqual(coldReader().pendingDeviceSyncActions(), actions)
  assert.equal(await session.flushAsync(), true)
  assert.deepEqual(coldReader().pendingDeviceSyncActions(), actions.filter((_, i) => i !== 2 && i !== 6))
  turn(2)
  assert.equal(session.flush(), true)
  store.update(state => { state.readingReceipts = actions.filter(row => row.space === 'a').map(receipt) })
  turn(3)
  await session.prepareDeviceSyncOutbox(noop)
  assert.equal(await session.flushAsync(), true)
  const remaining = actions.filter((row, i) => row.space === 'b' && i !== 2 && i !== 6)
  assert.deepEqual(session.pendingDeviceSyncActions(), remaining)
  assert.deepEqual(coldReader().pendingDeviceSyncActions(), remaining)
  assert.equal(coldReader().getProgress('book').pageIndex, 3)
})

test('a synchronous exit wins over a pending receipt scan and uses the live acknowledgements', async () => {
  const { reader, coldReader, store } = await readingDevice(engineFixture(), A, new Map())
  const position = { id: 'p', space: 'a', source: 's', work: 'old', comicId: 'old', chapterId: 'c',
    page: 1, total: 4, date: 10, complete: false, recent: undefined, observedActions: [], positionSeen: [], recentSeen: [],
    recentCleared: [], readSeen: [] }
  const other = { ...position, space: 'b' }
  reader.adapter.activityDatabase().save({ progress: [], chapters: [], sourceHistory: [], syncPositions: [position, other] })
  const session = coldReader()
  const turn = pageIndex => session.saveProgress({ comicId: 'book', chapterId: 'c', pageIndex, totalPages: 20,
    progressRatio: pageIndex / 20, completed: false, updatedAt: 300 + pageIndex })
  const receipt = row => ({ key: JSON.stringify([row.space, row.comicId, row.chapterId]), id: row.id })
  store.update(state => {
    state.readingReceipts = Array.from({ length: 400 }, (_, i) => receipt({ ...position, chapterId: String(i) }))
    state.readingReceipts.push(receipt(position))
  })
  turn(1)
  const pending = session.flushAsync()
  store.update(state => { state.readingReceipts = [receipt(other)] })
  turn(2)
  assert.equal(session.flush(), true)
  assert.equal(await pending, true)
  assert.equal(coldReader().getProgress('book').pageIndex, 2)
  assert.deepEqual(coldReader().pendingDeviceSyncPositions(), [position])
})

test('a page turn during a large journal write wins before publication and the same sync can retry', async () => {
  const device = await readingDevice(engineFixture(), A, new Map())
  const { owner, reader, coldReader, files, filesDir } = device
  const source = 'com.example.reader', work = 'book', comicId = source + ':' + work
  const changes = Array.from({ length: 240 }, (_, index) =>
    ({ key: data.syncKey(['read', source, work, String(index)]), value: 'true' }))
  const path = filesDir + '/device-sync-local-commit.v1.json'
  let published = 0
  const commit = () => owner.commit([{ group: 'reading', changes }], [], async () =>
    ({ check: noop, publish: () => published++, dispose: async () => {} }))
  device.onWrite(file => {
    if (file !== path + '.tmp') return
    reader.saveProgress({ comicId, chapterId: '10', pageIndex: 5, totalPages: 20,
      progressRatio: 0.3, completed: false, updatedAt: 200 })
  })
  await assert.rejects(commit(), /sync_local_changed/)
  assert.equal(published, 0)
  assert.equal(coldReader().getProgress(comicId).pageIndex, 5)
  assert.equal(coldReader().isChapterRead(comicId, '239'), false)
  device.onWrite(noop)
  await commit()
  assert.equal(published, 1)
  assert.equal(coldReader().getProgress(comicId).pageIndex, 5)
  assert.equal(coldReader().isChapterRead(comicId, '239'), true)
  assert.equal(files.has(path), false)
  assert.equal(files.has(path + '.tmp'), false)
})

test('background page turns retain chapter order and cannot replace a newer durable edit', async t => {
  let stage = async () => {}
  const device = await readingDevice(engineFixture(), A, new Map(), false, () => stage())
  const { reader, coldReader } = device
  const comicId = 'book'
  function turn(chapterId, pageIndex) {
    reader.saveProgress({ comicId, chapterId, pageIndex, totalPages: 20,
      updatedAt: 0, progressRatio: (pageIndex + 1) / 20, completed: false })
  }
  reader.addReadingSession({ comicId, chapterId: 'earlier', startedAt: 1, endedAt: 2, pagesRead: 1 })
  assert.equal(reader.flush(), true)
  // The background flush can cross several chapters in the same clock tick.
  // The last turn, not the chapter's previous insertion order, wins.
  const now = Date.now()
  t.mock.method(Date, 'now', () => now)
  turn('earlier', 3)
  turn('later', 5)
  turn('earlier', 6)
  assert.equal(await reader.flushAsync(), true)
  const saved = coldReader()
  assert.equal(saved.getProgress(comicId).pageIndex, 6)
  assert.equal(saved.getProgress(comicId).chapterId, 'earlier')
  assert.equal(saved.getChapterProgress(comicId, 'later').pageIndex, 5)
  assert.equal(saved.listReadingSessions()[0].pagesRead, 1)

  let release, staged
  const readerStaged = new Promise(resolve => { staged = resolve })
  stage = () => new Promise(resolve => { release = resolve; staged() })
  turn('later', 7)
  const saving = reader.flushAsync()
  await readerStaged
  assert.equal(reader.removeHistoryEntries([comicId]), true)
  release()
  assert.equal(await saving, true)
  const removed = coldReader()
  assert.equal(removed.getProgress(comicId), undefined)
  assert.equal(removed.getChapterProgress(comicId, 'later').pageIndex, 7)
  // Moving a book out of history no longer discards its reading statistics.
  assert.equal(removed.listReadingSessions().length, 1)
  assert.equal(removed.lastChapterProgress(comicId).pageIndex, 7)
})

function shelfComic(source, work, categoryIds = [], url = 'https://works.example.test/title/12') {
  return { id: source + ':' + work, sourceRuntimeId: source, remoteResourceId: work, title: 'Series ' + work,
    sourceKind: 'private_library', sourcePath: url, sortTitle: work, preferredDirection: 'right_to_left',
    categoryIds, sourceMetadata: { sourceName: 'Source ' + source }, chapters: [], chapterCount: 0, pageCount: 0,
    createdAt: 1, updatedAt: 1, lastImportedAt: 1 }
}

test('bulk history removal preserves source priority, action order and atomic retry', async () => {
  const d = await readingDevice(engineFixture(), A, new Map())
  const source = 'org.example.books'
  const ids = ['a', 'b', 'c', 'd', 'offline'].map(id => source + ':' + id)
  const shelf = d.coldShelf()
  for (const id of ['a', 'b']) {
    d.persistence.upsertComicAndPersistLibraryStore(shelf.shelf, shelf.service, shelfComic(source, id))
  }
  const chapter = (comicId, chapterId, work) => ({
    comicId, chapterId, sourceIdentity: { source, work }, isRead: true, updatedAt: 100,
  })
  d.reader.adapter.activityDatabase().save({
    progress: ids.map(comicId => ({ comicId, chapterId: '1', pageIndex: 1, totalPages: 10,
      progressRatio: 0.2, completed: false, updatedAt: 100 })),
    sourceHistory: [{ comicId: ids[0], sourceId: source, mangaId: 'old-a', title: 'A', chapterId: '1' }],
    chapters: [chapter(ids[1], '1', ids[1]), chapter(ids[2], '1', 'wrong'), chapter(ids[2], '2', ids[2]),
      chapter(ids[2], '3', 'c')],
  })
  d.owner.readingFacts = () => ['c', 'd'].map(work => ({ key: data.syncKey(['recent', source, work]), value: '' }))
  Object.assign(d.engine, { active: () => ({ space: 'library' }), readingScope: () => 'reading',
    observed: () => [{ replica: A, sequence: 1 }] })
  const session = d.coldReader()
  const order = [ids[3], ids[1], ids[2], ids[4], ids[0]]
  d.rdb.failNextCommit()
  assert.equal(session.removeHistoryEntries(order, true), false)
  assert.equal(d.coldReader().listAllHistoryComicIds().length, ids.length)
  assert.deepEqual(d.coldReader().pendingDeviceSyncActions(), [])
  assert.equal(session.removeHistoryEntries(order, true), true)
  assert.deepEqual(d.coldReader().listAllHistoryComicIds(), [])
  const actions = d.coldReader().pendingDeviceSyncActions()
  assert.deepEqual(actions.map(row => row.work), ['d', 'b', ids[2], 'old-a'])
  assert.ok(actions.every(row => row.edits[0].kind === 'clear-observed'))
})

test('automatic first merge persists a shared chapter directory and unread count with no source installed', async () => {
  const transport = transportFixture()
  const fixture = engineFixture(transport.WriterWebDav)
  const a = await readingDevice(fixture, A, new Map(), true)
  const b = await readingDevice(fixture, B, new Map(), true)
  const source = 'org.example.login', work = 'account-book:series'
  const comic = shelfComic(source, work)
  comic.coverUri = comic.customCoverUri = 'file:///local/custom-cover.png'
  comic.sourceCoverUri = 'https://images.example.test/covers/series.jpg'
  comic.enhancedCoverUri = 'file:///local/enhanced-cover.png'
  comic.enhancedCoverModel = 'system'
  const ids = Array.from({ length: 440 }, (_, index) => 'stable-chapter-id:' + index)
  comic.sourceMetadata = { ...comic.sourceMetadata, sharedChapterIds: ids, chapterCatalogUpdatedAt: 123 }
  comic.chapterCount = ids.length
  const local = a.coldShelf()
  a.persistence.upsertComicAndPersistLibraryStore(local.shelf, local.service, comic)
  a.reader.markChapterReadStates([{ comicId: comic.id, chapterId: ids[0], isRead: true }],
    { sourceId: source, mangaId: work })
  assert.equal(a.reader.flush(), true)
  for (const device of [a, b]) {
    device.engine.setSelection(['shelf', 'reading'])
    await device.engine.saveConfiguration(transport.draft)
    device.engine.setEnabled(true)
    if (device === b) {
      const prepareReceipt = b.store.prepareReceipt.bind(b.store)
      b.store.prepareReceipt = async (...args) => {
        const receipt = await prepareReceipt(...args)
        assert.equal(b.coldShelf().shelf.getComic(comic.id), undefined)
        return { ...receipt, publish() {
          assert.ok(b.coldShelf().shelf.getComic(comic.id))
          throw new Error('synthetic_receipt_rename_failure')
        } }
      }
      await assert.rejects(b.engine.syncNow(), /synthetic_receipt_rename_failure/)
      assert.equal(b.store.load().localReceipt, undefined)
      assert.equal(b.coldShelf().shelf.getComic(comic.id), undefined)
      b.store.prepareReceipt = prepareReceipt
    }
    await device.engine.syncNow()
    assert.equal(device.engine.active().reviewRequired, false)
  }
  const received = b.coldShelf().shelf.getComic(comic.id)
  assert.equal(received.coverUri, comic.sourceCoverUri)
  assert.equal(received.customCoverUri, undefined)
  assert.equal(received.enhancedCoverUri, undefined)
  assert.equal(received.enhancedCoverModel, undefined)
  assert.equal(received.chapterCount, ids.length)
  assert.deepEqual(received.sourceMetadata.sharedChapterIds, ids)
  assert.equal(b.coldReader().unreadChapterCount(received), ids.length - 1)
  assert.equal(b.coldReader().comicReadingState(received), 'reading')
})

test('revoking a scope during the first network request neither applies it nor restores the old selection', async () => {
  const f = transportFixture()
  const fixture = engineFixture(f.WriterWebDav)
  const a = fixture.replica(A, [['reader-settings', new Map([[pageNumber, 'false']])]])
  const b = fixture.replica(B, [['reader-settings', new Map([[pageNumber, 'true']])]])
  b.snapshotExtras.set('reader-settings', { defaultKeys: [pageNumber] })
  a.engine.setSelection(['shelf', 'reader-settings'])
  await a.engine.saveConfiguration(f.draft)
  a.engine.setEnabled(true)
  await a.engine.syncNow()
  b.engine.setSelection(['shelf', 'reader-settings'])
  await b.engine.saveConfiguration(f.draft)
  b.engine.setEnabled(true)
  let enter, release
  const entered = new Promise(resolve => { enter = resolve })
  const resumed = new Promise(resolve => { release = resolve })
  f.onRequest(async (method, address) => {
    if (method === 'PROPFIND' && address === f.root) { enter(); await resumed }
  })
  const rejected = assert.rejects(b.engine.syncNow(), /connection_changed/)
  await entered
  b.engine.setSelection(['shelf'])
  release()
  await rejected
  f.onRequest(async () => {})
  await b.engine.syncNow()
  assert.deepEqual(b.engine.active().selected, ['shelf'])
  assert.equal(b.values.get('reader-settings').get(pageNumber), 'true')
  b.engine.setSelection(['shelf', 'reader-settings'])
  await b.engine.syncNow()
  assert.equal(b.values.get('reader-settings').get(pageNumber), 'false')
  b.values.get('reader-settings').set(pageNumber, 'true')
  await b.engine.syncNow()
  await a.engine.syncNow()
  assert.equal(a.values.get('reader-settings').get(pageNumber), 'true')
})

test('a missing settings shard keeps that group pending while the received bookshelf lands', async () => {
  const f = transportFixture()
  const fixture = engineFixture(f.WriterWebDav)
  const book = data.syncKey(['book', 'org.example.other', 'book:12'])
  const label = JSON.stringify({ title: 'Book 12', sourceName: 'Source' })
  const a = fixture.replica(A, [['shelf', new Map([[book, label]])],
    ['reader-settings', new Map([[pageNumber, 'false']])]])
  const b = fixture.replica(B, [])
  const groups = ['shelf', 'reader-settings']
  a.engine.setSelection(groups)
  await a.engine.saveConfiguration(f.draft)
  a.engine.setEnabled(true)
  await a.engine.syncNow()
  const published = [...f.files.entries()].find(([address]) => address.startsWith(f.writerRootV4) &&
    /\/[0-9]{16}-[0-9a-f]{64}(?:-[0-9a-f-]{36})?\.json$/.test(address))
  const settings = JSON.parse(published[1]).manifest.datasets.find(row => row.id === 'reader-settings-records')
  const path = f.writerObject(A, settings.shards[0])
  const body = f.files.get(path)
  assert.ok(f.files.delete(path))
  b.engine.setSelection(groups)
  await b.engine.saveConfiguration(f.draft)
  b.engine.setEnabled(true)
  const runtime = runtimeFixture({
    './DeviceSyncEngine': { SyncGroupError: fixture.SyncGroupError, syncRequiresExplicitReview: () => false },
  })
  runtime.engine = b.engine
  // A published shard may have moved to a temporarily invisible pack; keep
  // it pending while independent shelf data still lands.
  await assert.rejects(runtime.syncManually(), { message: 'sync_partial:sync_pack_not_found', group: 'reader-settings' })
  assert.equal(runtime.view.errorGroup, 'reader-settings')
  assert.equal(b.values.get('shelf').get(book), label)
  assert.equal(b.values.get('reader-settings')?.get(pageNumber), undefined)
  f.files.set(path, body)
  await runtime.syncManually()
  assert.equal(b.values.get('reader-settings').get(pageNumber), 'false')
  assert.equal(runtime.view.error, '')
  assert.equal(runtime.view.errorGroup, undefined)
})

test('a damaged current group falls back across writer segments for a new device without rewinding an existing one', async () => {
  const f = transportFixture()
  const fixture = engineFixture(f.WriterWebDav)
  const writer = new f.WriterWebDav(f.draft, [], undefined, A)
  const scope = ['shelf', 'reader-settings']
  const settings = 'reader-settings-records'
  const book = data.syncKey(['book', 'org.example.source', 'fallback'])
  const label = JSON.stringify({ title: 'Healthy group', sourceName: 'Source' })
  const first = [edit(facts.emptySyncFact(pageNumber), dot(A, 1), 'set', 'true'),
    edit(facts.emptySyncFact(animation), dot(A, 2), 'set', 'false')]
  const second = [edit(first[0], dot(A, 3), 'set', 'false'), edit(first[1], dot(A, 4), 'set', 'true')]
  const previous = wire.buildSyncDataset(settings, first, 1, undefined, data.syncBucketKey)
  const latest = wire.buildSyncDataset(settings, second, 1, previous.ref, data.syncBucketKey)
  assert.equal(latest.objects.length, 2, 'damage one of two separately updated shards')
  const shelf = dataset(data.SYNC_SHELF_CATALOG_DATASET, book, A, label)
  for (const [revision, datasets] of [[128, [previous]], [129, [latest, shelf]]]) {
    for (const d of datasets) for (const obj of d.objects) await writer.storeObject(obj, noop)
    await writer.publish(manifest(writer.spaceId(), datasets.map(d => d.ref), revision), '', noop, noop,
      [settings, data.SYNC_SHELF_CATALOG_DATASET])
  }
  const connect = async device => {
    device.engine.setSelection(scope)
    await device.engine.saveConfiguration(f.draft)
    device.engine.setEnabled(true)
  }
  const warm = fixture.replica(C)
  await connect(warm)
  await warm.engine.syncNow()
  assert.equal(warm.values.get('reader-settings').get(pageNumber), 'false')
  const shard = latest.objects[0]
  f.files.set(f.writerObject(A, shard.ref), 'broken')
  const cold = fixture.replica(B)
  await connect(cold)
  const firstWrites = f.trace.filter(row => row.method === 'PUT' && row.address.startsWith(f.writerRootV4)).length
  await assert.rejects(cold.engine.syncNow(), /sync_partial:sync_pack_not_found/)
  assert.deepEqual([...cold.values.get('reader-settings')].sort(), [[pageNumber, 'true'], [animation, 'false']].sort())
  assert.equal(cold.values.get('shelf').get(book), label)
  assert.equal(cold.engine.active().frontier.some(path => path.includes('/0000000000000129-')), true)
  assert.equal(f.trace.filter(row => row.method === 'PUT' && row.address.startsWith(f.writerRootV4)).length, firstWrites)
  await assert.rejects(warm.restart().syncNow(), /sync_partial:sync_pack_not_found/)
  assert.equal(warm.values.get('reader-settings').get(pageNumber), 'false')
  const explicit = fixture.replica(randomUUID(), [['reader-settings', new Map([[animation, 'true']])]])
  explicit.snapshotExtras.set('reader-settings', { defaultKeys: [animation], unsetKeys: [] })
  await connect(explicit)
  await assert.rejects(explicit.engine.syncNow(), /sync_partial:sync_pack_not_found/)
  assert.equal(explicit.values.get('reader-settings').get(animation), 'true',
    'an explicitly stored default is not an unset setting eligible for fallback')
  warm.values.get('reader-settings').set(animation, 'false')
  warm.engine.recordEdits('reader-settings', [{ key: animation, kind: 'set', value: 'false' }])
  const pending = structuredClone(warm.engine.active().groups.find(group => group.id === 'reader-settings').pending)
  assert.ok(pending.length > 0)
  await assert.rejects(warm.restart().syncNow(), /sync_partial:sync_pack_not_found/)
  assert.deepEqual(warm.engine.active().groups.find(group => group.id === 'reader-settings').pending, pending)
  f.files.set(f.writerObject(A, shard.ref), shard.body)
  await cold.restart().syncNow()
  assert.equal(cold.values.get('reader-settings').get(pageNumber), 'false')
  assert.equal(cold.values.get('reader-settings').get(animation), 'true')
  assert.equal(f.trace.filter(row => row.method === 'PUT' && row.address.startsWith(f.writerRootV4)).length, firstWrites)
  await warm.restart().syncNow()
  assert.equal(warm.engine.active().groups.find(group => group.id === 'reader-settings').pending.length, 0)
  await cold.restart().syncNow()
  assert.equal(cold.values.get('reader-settings').get(animation), 'false')
})

test('the writer can retry a healthy group publication without revalidating an unchanged damaged group', async () => {
  const f = transportFixture()
  const fixture = engineFixture(f.WriterWebDav)
  const book = data.syncKey(['book', 'org.example.source', 'healthy'])
  const label = JSON.stringify({ title: 'Healthy', sourceName: 'Source' })
  const writer = fixture.replica(A, [['reader-settings', new Map([[pageNumber, 'false']])]])
  writer.engine.setSelection(['shelf', 'reader-settings'])
  await writer.engine.saveConfiguration(f.draft)
  writer.engine.setEnabled(true)
  await writer.engine.syncNow()
  const prior = (await new f.WriterWebDav(f.draft, [], undefined, A).readManifest(noop)).own
  const broken = prior.datasets.find(ref => ref.id === 'reader-settings-records')
  const shardPath = f.writerObject(A, broken.shards[0])
  const body = f.files.get(shardPath)
  f.files.delete(shardPath)
  writer.values.set('shelf', new Map([[book, label]]))
  f.faults.push('before-accept')
  const reopened = writer.restart()
  await assert.rejects(reopened.syncNow(), /sync_remote_result_unknown/)
  assert.deepEqual(writer.store.load().intent.writtenDatasets, [data.SYNC_SHELF_CATALOG_DATASET])
  await assert.rejects(writer.restart().syncNow(), /sync_partial:sync_pack_not_found/)
  const current = (await new f.WriterWebDav(f.draft, [], undefined, A).readManifest(noop)).own
  assert.deepEqual(current.datasets.find(ref => ref.id === broken.id), broken)
  const receiver = fixture.replica(B)
  receiver.engine.setSelection(['shelf'])
  await receiver.engine.saveConfiguration(f.draft)
  receiver.engine.setEnabled(true)
  await receiver.engine.syncNow()
  assert.equal(receiver.values.get('shelf').get(book), label)
  f.files.set(shardPath, body)
  await writer.restart().syncNow()
})

test('source shelf and category survive an interrupted move; retry publishes both, and a new favorite stays uncategorized', async () => {
  const transport = transportFixture()
  const fixture = engineFixture(transport.WriterWebDav)
  const a = await readingDevice(fixture, A, new Map(), true)
  const b = await readingDevice(fixture, B, new Map(), true)
  const c = await readingDevice(fixture, C, new Map(), true)
  const connect = async device => {
    await device.engine.testConnection(transport.draft)
    await device.engine.confirm((await device.engine.prepare(transport.draft, ['shelf'])).token, [])
  }
  const local = a.coldShelf()
  const category = a.persistence.createCustomCategoryAndPersistLibraryStore(local.shelf, local.service, 'Reading')
  const original = shelfComic('com.example.public', 'old', [category.id])
  const target = shelfComic('org.example.login', 'new', [category.id], 'https://works.example.test/title/12?session_id=private')
  a.persistence.upsertComicAndPersistLibraryStore(local.shelf, local.service, original)
  await a.runtime.libraryEdits
  await connect(a)
  await connect(b)
  assert.equal(b.coldShelf().shelf.getComic(original.id).sourcePath, original.sourcePath)
  assert.equal(b.coldShelf().shelf.listCustomCategories()[0].name, 'Reading')
  assert.deepEqual(b.coldShelf().shelf.getComic(original.id).categoryIds, [category.id])
  a.persistence.upsertComicAndPersistLibraryStore(local.shelf, local.service, target)
  a.persistence.removeComicRecordAndPersistLibraryStore(local.shelf, local.service, original.id, target)
  assert.equal(a.coldShelf().shelf.listSyncShelfMoves()[0].target.toSource, target.sourceRuntimeId)
  const backup = a.persistence.libraryStoreBackupPayload(a.backupExport.serializeLibraryStoreForBackup(a.coldShelf().shelf))
  assert.equal(JSON.parse(backup).syncShelfMoves, undefined)
  await a.runtime.libraryEdits
  transport.faults.push('before-accept')
  await assert.rejects(a.engine.syncNow(), /sync_remote_result_unknown/)
  await b.engine.syncNow()
  assert.ok(b.coldShelf().shelf.getComic(original.id))
  assert.equal(b.coldShelf().shelf.getComic(target.id), undefined)
  await a.engine.syncNow()
  await b.engine.syncNow()
  assert.equal(b.coldShelf().shelf.getComic(original.id), undefined)
  const received = b.coldShelf().shelf.getComic(target.id)
  assert.equal(received.categoryIds.length, 1)
  assert.match(received.sourcePath, /^source:\/\//)
  assert.equal([...transport.files.values()].some(value => value.includes('session_id=private')), false)
  const firstMerge = c.coldShelf()
  c.persistence.upsertComicAndPersistLibraryStore(firstMerge.shelf, firstMerge.service, original)
  await connect(c)
  assert.equal(c.coldShelf().shelf.getComic(original.id), undefined)
  assert.equal(c.engine.active().reviewRequired, false)
  const onB = b.coldShelf()
  b.persistence.upsertComicAndPersistLibraryStore(onB.shelf, onB.service, { ...original, categoryIds: [] })
  await b.runtime.libraryEdits
  await b.engine.syncNow()
  await a.engine.syncNow()
  await c.engine.syncNow()
  for (const device of [a, b, c]) assert.deepEqual(device.coldShelf().shelf.getComic(original.id).categoryIds ?? [], [])
})

test('shelf sync merges restored manual categories and repairs old automatic numbering without losing memberships', async () => {
  const transport = transportFixture()
  const fixture = engineFixture(transport.WriterWebDav)
  const a = await readingDevice(fixture, A, new Map(), true)
  const b = await readingDevice(fixture, B, new Map(), true)
  const source = 'com.example.public'
  async function connect(device) {
    await device.engine.testConnection(transport.draft)
    const preview = await device.engine.prepare(transport.draft, ['shelf'])
    await device.engine.confirm(preview.token, preview.conflicts.map(conflict =>
      ({ group: conflict.group, key: conflict.key, useLocal: true })))
  }
  function add(device, work, category) {
    const { shelf, service } = device.coldShelf()
    const comic = shelfComic(source, work, [category])
    device.persistence.upsertComicAndPersistLibraryStore(shelf, service, comic)
    return comic.id
  }
  const original = a.coldShelf()
  // This is a pre-upgrade category that the old client published under a
  // replica-specific WebDAV key before another device restored its backup.
  const category = { ...original.shelf.createCustomCategory('Reading'), id: 'custom_100_1' }
  original.shelf.replaceCustomCategories([category])
  const numberedByUser = original.shelf.createCustomCategory('Reading (2)')
  a.persistence.writeLiveLibrarySnapshot(a.filesDir, a.backupExport.serializeLibraryStoreForBackup(original.shelf))
  const backup = a.persistence.libraryStoreBackupPayload(a.backupExport.serializeLibraryStoreForBackup(original.shelf))
  const restored = b.coldShelf()
  b.persistence.hydrateLibraryStoreFromJson(restored.shelf, backup)
  b.persistence.writeLiveLibrarySnapshot(b.filesDir, backup)
  const local = add(b, 'local', category.id)
  const remote = add(a, 'remote', category.id)
  const separate = add(b, 'separate', numberedByUser.id)
  const shared = add(a, 'shared', category.id)
  add(b, 'shared', category.id)
  const partlyRemoved = add(a, 'partly-removed', category.id)
  add(b, 'partly-removed', category.id)
  await connect(a)
  await connect(b)
  const assertShelf = (device, name = 'Reading') => {
    const shelf = device.coldShelf().shelf
    assert.deepEqual(shelf.listCustomCategories().map(item => item.name).sort(), [name, 'Reading (2)'].sort())
    assert.deepEqual(shelf.getComic(local).categoryIds, [category.id])
    assert.deepEqual(shelf.getComic(remote).categoryIds, [category.id])
    assert.deepEqual(shelf.getComic(separate).categoryIds, [numberedByUser.id])
    return shelf
  }
  assert.deepEqual(assertShelf(b).getComic(shared).categoryIds, [category.id])
  const beforeReceivingAlias = a.coldShelf()
  a.persistence.upsertComicAndPersistLibraryStore(beforeReceivingAlias.shelf, beforeReceivingAlias.service,
    { ...beforeReceivingAlias.shelf.getComic(partlyRemoved), categoryIds: [] })
  await a.runtime.libraryEdits
  await a.engine.syncNow()
  await b.engine.syncNow()
  for (const device of [a, b]) assert.deepEqual(assertShelf(device).getComic(partlyRemoved).categoryIds, [category.id])

  // A clean client joining this already-populated WebDAV has no backup or
  // local projection. It must still see one category and both writers' books.
  const remoteOnly = await readingDevice(fixture, C, new Map(), true)
  await connect(remoteOnly)
  const fromServer = remoteOnly.coldShelf().shelf
  const serverCategory = fromServer.listCustomCategories().find(item => item.name === 'Reading')
  assert.deepEqual(fromServer.listCustomCategories().map(item => item.name).sort(), ['Reading', 'Reading (2)'])
  for (const id of [local, remote, shared, partlyRemoved]) assert.deepEqual(fromServer.getComic(id).categoryIds, [serverCategory.id])

  // Replay a persisted pre-upgrade shelf with both original wire IDs. The
  // server already has every member, so a receive-only diff cannot fix it.
  const libraryFile = b.filesDir + '/' + b.persistence.LIBRARY_STORE_PERSISTENCE_FILE_NAME
  const projectionFile = b.filesDir + '/device-sync-projection.v1.json'
  const library = b.persistence.readLibraryBackupDocument(b.filesDir)
  const projection = JSON.parse(b.files.get(projectionFile))
  const alias = projection.categories.find(row => row.mergedInto === category.id)
  const primary = projection.categories.find(row => row.local === category.id)
  assert.ok(alias && primary)
  const oldName = 'Reading (3)'
  const old = library.customCategories.find(item => item.id === category.id)
  // A cloud download can restore the old row before the WebDAV alias changes.
  b.persistence.writeLiveLibrarySnapshot(b.filesDir, JSON.stringify({ ...library,
    customCategories: library.customCategories.concat({ ...old, id: alias.local, sortOrder: old.sortOrder + 1 }) }))
  const snapshot = await b.owner.snapshot('shelf', true)
  const order = snapshot.values.find(row => row.key === data.syncKey(['order']))
  const sharedOrder = JSON.parse(order.value)
  assert.equal(sharedOrder.filter(key => key === alias.shared).length, 1)
  data.checkSyncGroupFact('shelf', facts.applySyncEdit(facts.emptySyncFact(order.key),
    { kind: 'set', value: order.value, version: dot(B, 1), observed: [] }))
  library.customCategories.push({ ...old, id: alias.local, name: oldName, sortOrder: library.customCategories.length })
  for (const row of library.comics) {
    if (!row.categoryIds.includes(category.id)) continue
    row.categoryIds = [primary, alias].filter(item => item.members.includes(row.id)).map(item => item.local)
  }
  alias.displayedName = oldName
  delete alias.mergedInto
  delete alias.members
  delete primary.members
  b.persistence.writeLiveLibrarySnapshot(b.filesDir, JSON.stringify(library))
  b.files.set(projectionFile, JSON.stringify(projection))
  await b.engine.syncNow()
  assert.deepEqual(assertShelf(b).getComic(shared).categoryIds, [category.id])

  const next = b.coldShelf()
  b.persistence.renameCustomCategoryAndPersistLibraryStore(next.shelf, next.service, category.id, 'Current')
  b.persistence.upsertComicAndPersistLibraryStore(next.shelf, next.service, { ...next.shelf.getComic(shared), categoryIds: [] })
  await b.runtime.libraryEdits
  await b.engine.syncNow()
  await a.engine.syncNow()
  for (const device of [a, b]) assert.deepEqual(assertShelf(device, 'Current').getComic(shared).categoryIds ?? [], [])
  const published = transport.trace.filter(request => request.method === 'PUT').length
  await a.engine.syncNow()
  await b.engine.syncNow()
  assert.equal(transport.trace.filter(request => request.method === 'PUT').length, published)
})

test('an already-published legacy backup alias is repaired in WebDAV and keeps both shelves intact', async () => {
  const transport = transportFixture()
  const writer = new transport.WriterWebDav(transport.draft, [], undefined, A)
  const original = A
  const copied = data.syncSharedCategoryId(B, 'custom_sync_' + original)
  const originalKey = data.syncKey(['category', original])
  const copiedKey = data.syncKey(['category', copied])
  const manualKey = data.syncKey(['category', C])
  const source = 'com.example.public'
  const values = [
    [originalKey, '"Reading"', A],
    [copiedKey, '"Reading (3)"', B],
    [manualKey, '"Reading (2)"', B],
    [data.syncKey(['book', source, 'original']), '{"title":"Original","sourceName":"Public"}', A],
    [data.syncKey(['book', source, 'copy']), '{"title":"Copy","sourceName":"Public"}', B],
    [data.syncKey(['member', source, 'original', original]), 'true', A],
    [data.syncKey(['member', source, 'copy', copied]), 'true', B],
  ]
  const seeded = wire.buildSyncDataset(data.SYNC_SHELF_CATALOG_DATASET, values.map(([key, value, replica], i) =>
    edit(facts.emptySyncFact(key), dot(replica, i + 1), 'set', value)), 1, undefined, data.syncBucketKey)
  for (const object of seeded.objects) await writer.storeObject(object, noop)
  await writer.publish(manifest(writer.spaceId(), [seeded.ref]), '', noop, noop, [seeded.ref.id])
  const receiver = await readingDevice(engineFixture(transport.WriterWebDav), C, new Map(), true)
  receiver.engine.setSelection(['shelf'])
  await receiver.engine.saveConfiguration(transport.draft)
  receiver.engine.setEnabled(true)
  transport.faults.push('before-accept')
  await assert.rejects(receiver.engine.syncNow(), /sync_remote_result_unknown/)
  await receiver.engine.syncNow()
  const shelf = receiver.coldShelf().shelf
  assert.deepEqual(shelf.listCustomCategories().map(item => item.name).sort(), ['Reading', 'Reading (2)'])
  const category = shelf.listCustomCategories().find(item => item.name === 'Reading')
  for (const work of ['original', 'copy']) assert.deepEqual(shelf.getComic(source + ':' + work).categoryIds, [category.id])

  const readback = new transport.WriterWebDav(transport.draft, [], undefined, C)
  const own = (await readback.readManifest(noop)).own
  const ref = own.datasets.find(item => item.id === seeded.ref.id)
  const repaired = (await Promise.all(ref.shards.map(async shard =>
    wire.decodeSyncShard(ref.id, shard, await readback.readObject(shard, noop), data.syncBucketKey)))).flat()
  assert.equal(facts.syncVisibleValue(repaired.find(fact => fact.key === copiedKey)), '"Reading"')
  const puts = transport.trace.filter(row => row.method === 'PUT').length
  await receiver.engine.syncNow()
  assert.equal(transport.trace.filter(row => row.method === 'PUT').length, puts)
})

test('an unsendable legacy reading capture is settled once without changing saved reading progress', async () => {
  const transport = transportFixture()
  const device = await readingDevice(engineFixture(transport.WriterWebDav), A, new Map(), true)
  await device.engine.testConnection(transport.draft)
  await device.engine.confirm((await device.engine.prepare(transport.draft, ['reading'])).token, [])
  device.runtime.refresh()
  const source = 'com.example.public', work = 'legacy-book', chapterId = 'chapter'
  const comicId = source + ':' + work
  const file = device.filesDir + '/reader-sessions.v1.json'
  const reader = { schemaVersion: 4, ...device.backupExportReader() }
  const progress = { comicId, chapterId, pageIndex: 1, totalPages: 2, updatedAt: 10, progressRatio: 1, completed: false }
  const capture = { id: 'old-invalid-capture', space: device.engine.active().space, source, work, comicId, chapterId,
    page: 9, total: 2, date: 10, complete: false, observedActions: [], positionSeen: [], recentSeen: [], recentCleared: [], readSeen: [] }
  reader.progress = [progress]
  reader.syncPositions = [capture]
  device.reader.adapter.activityDatabase().save(reader)
  device.reader.reload()
  await device.runtime.syncManually()
  assert.equal(device.owner.readingAcknowledged(capture), true)
  assert.equal(device.engine.active().groups.find(group => group.id === 'reading').pending.length, 0)
  assert.equal(device.coldReader().getProgress(comicId).pageIndex, 1)
  const receipts = device.store.load().readingReceipts.length
  await device.runtime.syncManually()
  assert.equal(device.store.load().readingReceipts.length, receipts)
  assert.equal(device.coldReader().getProgress(comicId).pageIndex, 1)
})

test('automatic and focused sync take clearly newer cloud resume positions without overriding a newer local branch', async () => {
  const transport = transportFixture()
  const fixture = engineFixture(transport.SharedWebDav)
  const a = await readingDevice(fixture, A, new Map(), true)
  const b = await readingDevice(fixture, B, new Map(), true)
  const source = 'com.example.public', chapter = 'chapter'
  for (const device of [a, b]) {
    await device.engine.testConnection(transport.draft)
    await device.engine.confirm((await device.engine.prepare(transport.draft, ['reading'])).token, [])
  }
  const save = (device, work, page, date) => {
    const comicId = source + ':' + work
    device.reader.saveSourceHistory({ comicId, sourceId: source, mangaId: work, title: work, sourceName: 'Public',
      chapterId: chapter, chapterTitle: 'Chapter' })
    device.reader.saveProgress({ comicId, chapterId: chapter, pageIndex: page, totalPages: 30, updatedAt: date,
      progressRatio: (page + 1) / 30, completed: false })
    assert.equal(device.reader.flush(), true)
    device.engine.recordEdits('reading', [
      { key: data.syncKey(['recent', source, work]), kind: 'set',
        value: JSON.stringify(data.syncReadingRecent(source, chapter, date, work, 'Public', 'Chapter', page)) },
      { key: data.syncKey(['position', source, work, chapter]), kind: 'set',
        value: JSON.stringify(data.syncReadingPosition(page, 30, date)) },
    ])
  }
  for (const work of ['automatic', 'focused', 'newer-local']) {
    save(a, work, 21, 200)
    save(b, work, 7, work === 'newer-local' ? 300 : 100)
  }
  await a.engine.syncNow()
  const focused = await b.engine.syncReadingWork(source, 'focused')
  assert.equal(focused.applied, true)
  assert.equal(focused.conflict, undefined)
  await b.engine.syncNow()
  for (const work of ['automatic', 'focused']) {
    assert.equal(b.coldReader().getProgress(source + ':' + work).pageIndex, 21)
  }
  assert.equal(b.coldReader().getProgress(source + ':newer-local').pageIndex, 7)
  const heldWorks = () => Array.from(new Set(b.engine.active().groups.find(g => g.id === 'reading').pending.map(item =>
    data.syncKeyParts(item.key)[2])))
  assert.deepEqual(heldWorks(), ['newer-local'])
  const decision = (await b.engine.syncReadingWork(source, 'newer-local')).conflict
  assert.ok(decision)
  await b.engine.syncNow()
  assert.deepEqual(heldWorks(), ['newer-local'])
  await b.engine.resolveReadingWork(decision, false, b.engine.requestGuard())
  await b.engine.syncNow()
  await a.engine.syncNow()
  assert.equal(b.coldReader().getProgress(source + ':newer-local').pageIndex, 7)
  assert.equal(a.coldReader().getProgress(source + ':newer-local').pageIndex, 7)
})

test('keeping local restores the saved chapter while an obsolete choice leaves a newer save intact', async () => {
  const transport = transportFixture()
  const fixture = engineFixture(transport.SharedWebDav)
  const local = await readingDevice(fixture, A, new Map(), true)
  const remote = await readingDevice(fixture, B, new Map(), true)
  const source = 'com.example.reader', work = 'choice', comicId = source + ':' + work
  const save = (device, chapterId, pageIndex, updatedAt) => {
    device.reader.saveProgress({ comicId, chapterId, pageIndex, totalPages: 30, updatedAt,
      progressRatio: (pageIndex + 1) / 30, completed: false }, chapterId)
    assert.equal(device.reader.flush(), true)
  }
  for (const device of [local, remote]) {
    await device.engine.testConnection(transport.draft)
    await device.engine.confirm((await device.engine.prepare(transport.draft, ['reading'])).token, [])
    device.reader.saveSourceHistory({ comicId, sourceId: source, mangaId: work, title: 'Choice', sourceName: 'Public',
      chapterId: 'chapter-10', chapterTitle: 'chapter-10' })
  }
  save(remote, 'chapter-10', 3, 100)
  await remote.engine.syncNow()
  save(local, 'chapter-66', 11, 300)
  assert.equal(local.coldReader().getSourceHistory(comicId).chapterId, 'chapter-66')
  // Reproduce the two incompatible persisted rows that the original device
  // reported, then open via the current progress and resolve the old branch.
  local.reader.saveSourceHistory({ comicId, sourceId: source, mangaId: work, title: 'Choice', sourceName: 'Public',
    chapterId: 'chapter-10', chapterTitle: 'chapter-10' })
  assert.equal(local.reader.flush(), true)
  const current = local.coldReader().getSourceHistoryForResume(comicId)
  assert.equal(current.chapterId, 'chapter-66')
  assert.equal(current.chapterTitle, undefined)
  const date = local.coldReader().getProgress(comicId).updatedAt
  const recent = data.syncReadingRecent(source, current.chapterId, date, 'Choice', 'Public', 'chapter-66', 11)
  const saved = { recent, position: data.syncReadingPosition(11, 30, date),
    chapter: current.chapterId, page: 11, total: 30, date }
  const { conflict } = await local.engine.syncReadingWork(source, work, saved)
  assert.equal(conflict.local.chapter, 'chapter-66')
  assert.equal(conflict.remote.chapter, 'chapter-10')
  const index = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/Index.ets'), 'utf8')
  const syntax = ts.createSourceFile('Index.ts', index.replace(/\bstruct /g, 'class '), ts.ScriptTarget.Latest, true)
  const method = syntax.statements.find(node => ts.isClassDeclaration(node) &&
    node.members.some(row => row.name?.text === 'resolveReadingResumeConflict')).members
    .find(row => row.name?.text === 'resolveReadingResumeConflict')
  const ui = ts.transpileModule('class Resume {' + method.getText(syntax) + '}', {
    compilerOptions: { target: ts.ScriptTarget.ES2020 },
  }).outputText
  const failures = []
  const sourceSession = compile('../model/SourceReaderSession', {
    './ReaderChapterSequence': {}, './ChapterOrderLocalStore': localOrderPort,
  })
  const Resume = new Function('appDeviceSync', 'sourceReaderSessionRequestFromHistory',
    'mergeSourceReaderResumeRequest', 'DiagnosticLogger', 'AppStrings', ui + '\nreturn Resume')(
    { resolveReadingResumeConflict: (conflict, useRemote) =>
      local.engine.resolveReadingWork(conflict, useRemote, local.engine.requestGuard()) },
    sourceSession.sourceReaderSessionRequestFromHistory,
    sourceSession.mergeSourceReaderResumeRequest,
    { info: noop, exception: (_category, _event, error) => failures.push(error.message) }, { get: key => key })
  const opened = []
  const hints = []
  const page = new Resume()
  Object.assign(page, { readerSessionStore: local.reader, openSourceReader: async request => opened.push(request.chapterId),
    libraryStore: { getComicSummary: () => undefined },
    showToast: message => hints.push(message) })
  await page.resolveReadingResumeConflict(conflict, false, { comicId })
  assert.deepEqual(opened, ['chapter-66'])
  assert.equal(local.coldReader().getSourceHistory(comicId).chapterId, 'chapter-66')
  assert.equal(local.coldReader().getProgress(comicId).pageIndex, 11)
  save(local, 'chapter-67', 1, 400)
  await page.resolveReadingResumeConflict(conflict, false, { comicId })
  assert.deepEqual(opened, ['chapter-66'])
  assert.deepEqual(failures, ['sync_local_changed'])
  assert.deepEqual(hints, ['device_sync_progress_resolve_failed'])
  assert.equal(local.coldReader().getProgress(comicId).chapterId, 'chapter-67')
})

test('resolving a same-page conflict with newer known timestamp works for both local and remote choices', async () => {
  const transport = transportFixture()
  const fixture = engineFixture(transport.SharedWebDav)
  const local = await readingDevice(fixture, A, new Map(), true)
  const remote = await readingDevice(fixture, B, new Map(), true)
  const source = 'zh.test'
  const work = 'same-page-conflict'
  const comicId = source + ':' + work
  const setupDevice = async device => {
    await device.engine.testConnection(transport.draft)
    await device.engine.confirm((await device.engine.prepare(transport.draft, ['reading'])).token, [])
    device.reader.saveSourceHistory({ comicId, sourceId: source, mangaId: work, title: 'SamePage',
      sourceName: 'Public', chapterId: 'chapter-1', chapterTitle: 'Ch 1' })
  }
  await setupDevice(local)
  await setupDevice(remote)

  remote.reader.saveProgress({ comicId, chapterId: 'chapter-1', pageIndex: 0, totalPages: 20, updatedAt: 500,
    progressRatio: 1 / 20, completed: false }, 'Ch 1')
  assert.equal(remote.reader.flush(), true)
  await remote.engine.syncNow()

  local.reader.saveProgress({ comicId, chapterId: 'chapter-1', pageIndex: 2, totalPages: 20, updatedAt: 400,
    progressRatio: 3 / 20, completed: false }, 'Ch 1')
  assert.equal(local.reader.flush(), true)
  const date = local.coldReader().getProgress(comicId).updatedAt
  const saved = {
    recent: data.syncReadingRecent(source, 'chapter-1', date, 'SamePage', 'Public', 'Ch 1', 2),
    position: data.syncReadingPosition(2, 20, date),
    chapter: 'chapter-1', page: 2, total: 20, date,
  }
  const { conflict } = await local.engine.syncReadingWork(source, work, saved)
  assert.ok(conflict)
  assert.equal(conflict.local.page, 2)
  assert.equal(conflict.remote.page, 0)

  // Both Keep Local and Use Remote must resolve cleanly even when expectedLocal.date
  // is skewed compared to the projected snapshot timestamp (and even with pending flush).
  const skewedConflict = {
    ...conflict,
    local: { ...conflict.local, date: date - 50 },
  }
  await local.engine.resolveReadingWork(skewedConflict, false, local.engine.requestGuard())
  assert.equal(local.coldReader().getProgress(comicId).pageIndex, 2)

  // A subsequent real local page turn must still be protected by sync_local_changed.
  local.reader.saveProgress({ comicId, chapterId: 'chapter-1', pageIndex: 4, totalPages: 20, updatedAt: 900,
    progressRatio: 5 / 20, completed: false }, 'Ch 1')
  assert.equal(local.reader.flush(), true)
  await assert.rejects(
    () => local.engine.resolveReadingWork(skewedConflict, true, local.engine.requestGuard()),
    /sync_local_changed/,
  )
  assert.equal(local.coldReader().getProgress(comicId).pageIndex, 4)

  // Re-syncing for the new page and choosing Use Remote switches cleanly to page 0.
  const latestDate = local.coldReader().getProgress(comicId).updatedAt
  const { conflict: conflict2 } = await local.engine.syncReadingWork(source, work, {
    recent: data.syncReadingRecent(source, 'chapter-1', latestDate, 'SamePage', 'Public', 'Ch 1', 4),
    position: data.syncReadingPosition(4, 20, latestDate),
    chapter: 'chapter-1', page: 4, total: 20, date: latestDate,
  })
  assert.ok(conflict2)
  await local.engine.resolveReadingWork(conflict2, true, local.engine.requestGuard())
  assert.equal(local.coldReader().getProgress(comicId).pageIndex, 0)
})

test('the next manual sync completes an interrupted local rollback and preserves a later Reader save', async () => {
  const transport = transportFixture()
  const fixture = engineFixture(transport.WriterWebDav)
  const a = await readingDevice(fixture, A, new Map(), true)
  const b = await readingDevice(fixture, B, new Map(), true)
  const original = b.coldShelf()
  const kept = b.persistence.createCustomCategoryAndPersistLibraryStore(original.shelf, original.service, 'Local')
  for (const device of [a, b]) {
    await device.engine.testConnection(transport.draft)
    await device.engine.confirm((await device.engine.prepare(transport.draft, ['shelf'])).token, [])
  }
  await a.engine.syncNow()
  const shelfChange = a.coldShelf()
  const category = a.persistence.createCustomCategoryAndPersistLibraryStore(shelfChange.shelf, shelfChange.service, 'Shared')
  const added = shelfComic('com.example.public', 'new', [category.id])
  a.persistence.upsertComicAndPersistLibraryStore(shelfChange.shelf, shelfChange.service, added)
  await a.runtime.libraryEdits
  await a.engine.syncNow()

  let projectionFailed = false
  let failedRollbacks = 0
  let storageRecovered = false
  b.rdb.beforeCommit(() => {
    if (projectionFailed && !storageRecovered) {
      failedRollbacks++
      throw new Error('volume still unavailable during rollback')
    }
  })
  b.onWrite(file => {
    if (!projectionFailed && file.endsWith('/device-sync-projection.v1.json')) {
      projectionFailed = true
      throw new Error('volume became unavailable')
    }

  })
  b.runtime.refresh()
  await assert.rejects(b.runtime.syncManually(), /sync_local_rollback_pending/)
  assert.equal(b.runtime.view.error, 'sync_local_rollback_pending')
  assert.equal(failedRollbacks, 1)
  const journal = b.filesDir + '/device-sync-local-commit.v1.json'
  assert.equal(b.files.has(journal), true)

  b.reader.saveProgress({ comicId: 'local-reader-book', chapterId: 'chapter', pageIndex: 2, totalPages: 5,
    updatedAt: Date.now(), progressRatio: 0.6, completed: false })
  await assert.rejects(b.runtime.syncManually(), /sync_local_rollback_pending/)
  assert.equal(failedRollbacks, 2)
  assert.equal(b.files.has(journal), true)

  storageRecovered = true
  await b.runtime.syncManually()
  assert.equal(b.files.has(journal), false)
  assert.equal(b.runtime.view.error, '')
  const received = b.coldShelf().shelf
  const receivedCategory = received.listCustomCategories().find(item => item.name === 'Shared')
  assert.equal(received.listCustomCategories().find(item => item.name === 'Local').id, kept.id)
  assert.deepEqual(received.getComic(added.id).categoryIds, [receivedCategory.id])
  assert.equal(b.coldReader().getProgress('local-reader-book').pageIndex, 2)
})

test('shelf sync round-trips smart rule changes using the same category ID', async () => {
  const transport = transportFixture()
  const fixture = engineFixture(transport.SharedWebDav)
  const a = await readingDevice(fixture, A, new Map(), true)
  const b = await readingDevice(fixture, B, new Map(), true)
  const first = a.coldShelf()
  const second = b.coldShelf()
  const manual = a.persistence.createCustomCategoryAndPersistLibraryStore(first.shelf, first.service, 'Favorites')
  b.persistence.createCustomCategoryAndPersistLibraryStore(second.shelf, second.service, 'Weekend')
  const group = { id: 'smart:1700000000000', name: 'Weekend', sortOrder: 2, createdAt: 1700000000000,
    updatedAt: 1700000000000, filters: [
      { method: 'category', value: manual.id, exclude: false },
      { method: 'downloaded', exclude: true },
    ] }
  a.persistence.replaceSmartCategoriesAndPersistLibraryStore(first.shelf, first.service, [group])
  for (const device of [a, b]) {
    await device.engine.testConnection(transport.draft)
    await device.engine.confirm((await device.engine.prepare(transport.draft, ['shelf'])).token, [])
  }
  const received = b.coldShelf()
  const groups = received.shelf.listSmartCategories()
  assert.equal(groups.length, 1)
  const synced = groups[0]
  assert.equal(synced.name, 'Weekend (2)')
  assert.equal(synced.sortOrder, 2)
  const receiverCategory = received.shelf.listCustomCategories().find(category => category.name === 'Favorites')
  assert.equal(receiverCategory.id, manual.id)
  assert.deepEqual(synced.filters.map(filter => [filter.method, filter.value, filter.exclude]),
    [['category', receiverCategory.id, false], ['downloaded', undefined, true]])
  // A read-back of the local display name and remapped rule must be identical on the wire.
  const smartRows = device => device.owner.snapshot('shelf', false).then(snapshot =>
    snapshot.values.filter(row => data.syncKeyParts(row.key)[0] === 'smart-category'))
  assert.deepEqual(await smartRows(a), await smartRows(b))
  synced.name = 'To catch up'
  synced.sortOrder = 1
  synced.filters[1] = { method: 'hasUnread', exclude: false }
  b.persistence.replaceSmartCategoriesAndPersistLibraryStore(received.shelf, received.service, [synced])
  await b.engine.syncNow()
  await a.engine.syncNow()
  const edited = a.coldShelf()
  const updated = edited.shelf.listSmartCategories()
  assert.equal(updated.length, 1)
  assert.equal(updated[0].id, group.id)
  assert.equal(updated[0].name, 'To catch up')
  assert.equal(updated[0].sortOrder, 1)
  assert.deepEqual(updated[0].filters.map(filter => [filter.method, filter.value, filter.exclude]),
    [['category', manual.id, false], ['hasUnread', undefined, false]])
  a.persistence.replaceSmartCategoriesAndPersistLibraryStore(edited.shelf, edited.service, [])
  await a.engine.syncNow()
  await b.engine.syncNow()
  assert.deepEqual(b.coldShelf().shelf.listSmartCategories(), [])
  assert.ok(b.coldShelf().shelf.listCustomCategories().some(category => category.id === receiverCategory.id))
  const writes = transport.trace.filter(request => request.method === 'PUT').length
  await b.engine.syncNow()
  await a.engine.syncNow()
  assert.deepEqual(a.coldShelf().shelf.listSmartCategories(), [])
  assert.equal(transport.trace.filter(request => request.method === 'PUT').length, writes)
})

test('shelf sync transfers category privacy and membership together, including a reverse change', async () => {
  const transport = transportFixture()
  const fixture = engineFixture(transport.SharedWebDav)
  const a = await readingDevice(fixture, A, new Map(), true)
  const b = await readingDevice(fixture, B, new Map(), true)
  const first = a.coldShelf()
  const source = 'com.example.public'
  const manual = a.persistence.createCustomCategoryAndPersistLibraryStore(first.shelf, first.service, 'Private shelf')
  const work = shelfComic(source, 'private-work', [manual.id])
  a.persistence.upsertComicAndPersistLibraryStore(first.shelf, first.service, work)
  a.persistence.setCustomCategoryPrivacyAndPersistLibraryStore(first.shelf, first.service, manual.id, true)
  for (const device of [a, b]) {
    await device.engine.testConnection(transport.draft)
    await device.engine.confirm((await device.engine.prepare(transport.draft, ['shelf'])).token, [])
  }
  const received = b.coldShelf()
  const category = received.shelf.listCustomCategories().find(row => row.name === 'Private shelf')
  assert.equal(category.id, manual.id)
  assert.equal(category.isPrivate, true)
  assert.deepEqual(received.shelf.getComic(work.id).categoryIds, [category.id])
  b.persistence.setCustomCategoryPrivacyAndPersistLibraryStore(received.shelf, received.service, category.id, false)
  await b.runtime.libraryEdits
  await b.engine.syncNow()
  await a.engine.syncNow()
  const restored = a.coldShelf().shelf
  assert.equal(restored.listCustomCategories().find(row => row.id === manual.id).isPrivate, false)
  assert.deepEqual(restored.getComic(work.id).categoryIds, [manual.id])
})

test('a remote deletion blocked by local notes commits its receipt without reloading the shelf', async () => {
  const device = await readingDevice(engineFixture(), A, new Map(), true)
  const source = 'com.example.public'
  const { shelf, service } = device.coldShelf()
  const category = device.persistence.createCustomCategoryAndPersistLibraryStore(shelf, service, 'Reading')
  const book = { ...shelfComic(source, 'kept-work', [category.id]), personalNotes: 'My notes' }
  device.persistence.upsertComicAndPersistLibraryStore(shelf, service, book)
  const notifications = []
  device.owner.publishWith(groups => notifications.push(...groups))
  let received = false
  await device.owner.commit([{ group: 'shelf', changes: [{ key: data.syncKey(['book', source, 'kept-work']), value: '' }] }],
    [], async () => ({ check: noop, publish: () => { received = true }, dispose: async () => {} }))
  assert.equal(received, true)
  assert.equal(device.coldShelf().shelf.getComic(book.id).personalNotes, 'My notes')
  const projection = JSON.parse(device.files.get(`${device.filesDir}/device-sync-projection.v1.json`))
  assert.deepEqual(projection.blockedShelf, [book.id])
  assert.deepEqual(notifications, [])
})

test('WebDAV keeps a smart category until the cloud deletes its definition, even when its rules go first', async () => {
  const transport = transportFixture()
  const fixture = engineFixture(transport.SharedWebDav)
  const definition = { id: 'smart:1afed9c2-2bd0-422c-856b-4c75f9abf7d6', name: 'Smart', sortOrder: 0,
    createdAt: 1, updatedAt: 1, filters: [{ method: 'downloaded', exclude: false }] }
  let raw = JSON.stringify({ schemaVersion: 1, comics: [], smartCategories: [definition] })
  const database = { shelfRevision: () => 0, readShelfSnapshot: async () => raw,
    writeShelfEdits: (_directory, _edits, image) => {
      const snapshot = JSON.parse(raw)
      if (image.smartCategories !== undefined) snapshot.smartCategories = image.smartCategories ?? undefined
      raw = JSON.stringify(snapshot)
    },
  }
  const first = await readingDevice(fixture, A, new Map(), true, undefined, database)
  const second = await readingDevice(fixture, B, new Map(), true)
  for (const device of [first, second]) {
    await device.engine.testConnection(transport.draft)
    await device.engine.confirm((await device.engine.prepare(transport.draft, ['shelf'])).token, [])
  }
  assert.equal(second.coldShelf().shelf.listSmartCategories()[0].id, definition.id)

  raw = JSON.stringify({ schemaVersion: 1, comics: [], smartCategories: [], incompleteSmartCategoryIds: [definition.id] })
  await first.engine.syncNow()
  await second.engine.syncNow()
  assert.equal(second.coldShelf().shelf.listSmartCategories()[0].id, definition.id)

  raw = JSON.stringify({ schemaVersion: 1, comics: [], smartCategories: [] })
  await first.engine.syncNow()
  await second.engine.syncNow()
  assert.deepEqual(second.coldShelf().shelf.listSmartCategories(), [])
})

test('RDB shelf receipt rolls back scoped rows and rejects an intervening local edit before publication', async () => {
  let raw
  let revision = 0
  const savedImages = []
  const readDomains = []
  const database = {
    shelfRevision: () => revision,
    readShelfSnapshot: async (_context, domain) => { readDomains.push(domain); return raw },
    writeShelfEdits: (_directory, edits, image) => {
      savedImages.push(image)
      assert.deepEqual(edits.comicIds, [changedWork.id])
      assert.deepEqual(edits.unchangedCatalogs, [changedWork.id])
      assert.deepEqual(image.works[0].chapters, [])
      revision++
    },
  }
  const device = await readingDevice(engineFixture(), A, new Map(), true, undefined, database)
  const source = 'com.example.public'
  const changedWork = shelfComic(source, 'changed')
  const { shelf } = device.coldShelf()
  shelf.createCustomCategory('A category')
  shelf.addComic(changedWork)
  shelf.addComic(shelfComic(source, 'untouched'))
  raw = device.backupExport.serializeLibraryStoreForBackup(shelf)
  const notifications = []
  device.owner.publishWith((groups, _reading, edits) => notifications.push({ groups, edits }))
  const coverUri = 'https://works.example.test/cover.png'
  const earlierRevision = wire.syncDigest(raw)
  const earlier = await device.owner.snapshot('shelf', false, undefined, undefined, false, earlierRevision)
  // A token from the retired whole-file codec is rebased to the row revision.
  assert.notEqual(earlier.revision, earlierRevision)
  const current = await device.owner.snapshot('shelf', false)
  assert.ok(readDomains.length > 0 && readDomains.every(domain => domain === 'shelf-sync'))
  assert.deepEqual(current.values, earlier.values)
  const commit = prepare => device.owner.commit([{ group: 'shelf',
    changes: [{ key: data.syncKey(['cover', source, 'changed']), value: JSON.stringify(coverUri) }] }],
    [{ group: 'shelf', revision: current.revision }], prepare)
  await assert.rejects(commit(async () => {
    revision++
    return { check: noop, publish: () => assert.fail('receipt was published'), dispose: async () => {} }
  }), /sync_local_changed/)
  assert.deepEqual(savedImages, [])
  await assert.rejects(commit(async () => ({ check: noop, dispose: async () => {},
    publish: () => { throw new Error('receipt_interrupted') } })), /receipt_interrupted/)
  assert.deepEqual(savedImages.map(image => image.works[0].coverUri), [coverUri, undefined])
  assert.deepEqual(notifications, [])
  await commit(async () => ({ check: noop, publish: noop, dispose: async () => {} }))
  assert.deepEqual(notifications.map(event => event.groups), [['shelf']])
  assert.equal(notifications[0].edits.after.works[0].coverUri, coverUri)
})

test('a received RDB deletion captures the full catalog of only the deleted work for rollback', async () => {
  let raw
  const work = shelfComic('com.example.public', 'removed')
  const deleted = { ...work, chapters: [{ id: 'chapter-1', pages: [{ id: 'page-1' }] }] }
  const saved = []
  const scopes = []
  const database = { shelfRevision: () => 0, readShelfSnapshot: async () => raw,
    readShelfWorksForRecovery: async (_context, ids) => { scopes.push(ids); return [deleted] },
    writeShelfEdits: (_directory, edits, image) => saved.push({ ids: edits.comicIds, works: image.works }),
  }
  const device = await readingDevice(engineFixture(), A, new Map(), true, undefined, database)
  const { shelf } = device.coldShelf()
  shelf.addComic(work)
  shelf.addComic(shelfComic('com.example.public', 'untouched'))
  raw = device.backupExport.serializeLibraryStoreForBackup(shelf)
  await assert.rejects(device.owner.commit([{ group: 'shelf', changes: [
    { key: data.syncKey(['book', 'com.example.public', 'removed']), value: '' },
  ] }], [], async () => ({ check: noop, dispose: async () => {},
    publish: () => { throw new Error('receipt_interrupted') } })), /receipt_interrupted/)
  assert.deepEqual(scopes, [[work.id]])
  assert.deepEqual(saved, [{ ids: [work.id], works: [] }, { ids: [work.id], works: [deleted] }])
})

test('a move keeps the original if the destination was independently removed, including a receiver with local notes', async () => {
  const transport = transportFixture()
  const fixture = engineFixture(transport.WriterWebDav)
  const a = await readingDevice(fixture, A, new Map(), true)
  const b = await readingDevice(fixture, B, new Map(), true)
  const original = shelfComic('com.example.public', 'old')
  const target = shelfComic('org.example.login', 'new')
  const left = a.coldShelf()
  for (const book of [original, target]) a.persistence.upsertComicAndPersistLibraryStore(left.shelf, left.service, book)
  for (const device of [a, b]) {
    await device.engine.testConnection(transport.draft)
    await device.engine.confirm((await device.engine.prepare(transport.draft, ['shelf'])).token, [])
  }
  const right = b.coldShelf()
  b.persistence.upsertComicAndPersistLibraryStore(right.shelf, right.service,
    { ...right.shelf.getComic(original.id), personalNotes: 'My notes' })
  b.persistence.removeComicRecordAndPersistLibraryStore(right.shelf, right.service, target.id)
  a.persistence.removeComicRecordAndPersistLibraryStore(left.shelf, left.service, original.id, target)
  await b.runtime.libraryEdits
  await b.engine.syncNow()
  await a.engine.syncNow()
  await b.engine.syncNow()
  assert.equal(b.coldShelf().shelf.getComic(target.id), undefined)
  assert.equal(b.coldShelf().shelf.getComic(original.id).personalNotes, 'My notes')
  assert.deepEqual(b.owner.blockedShelfItems(), [])
})

test('shelf receipts cannot update an unrelated row with the same storage ID', async () => {
  const transport = transportFixture()
  const fixture = engineFixture(transport.WriterWebDav)
  const a = await readingDevice(fixture, A, new Map(), true)
  const b = await readingDevice(fixture, B, new Map(), true)
  const original = shelfComic('org.example.source', 'same')
  const left = a.coldShelf()
  a.persistence.upsertComicAndPersistLibraryStore(left.shelf, left.service, original)
  const right = b.coldShelf()
  const resident = { ...original, sourceRuntimeId: undefined, sourceKind: 'komga_remote',
    remoteServerId: 'server', sourcePath: 'komga://server/same', title: 'Private library' }
  b.persistence.upsertComicAndPersistLibraryStore(right.shelf, right.service, resident)
  for (const device of [a, b]) {
    await device.engine.testConnection(transport.draft)
    await device.engine.confirm((await device.engine.prepare(transport.draft, ['shelf'])).token, [])
  }
  a.persistence.removeComicRecordAndPersistLibraryStore(left.shelf, left.service, original.id)
  await a.runtime.libraryEdits
  await a.engine.syncNow()
  await b.engine.syncNow()
  assert.equal(b.coldShelf().shelf.getComic(original.id).title, 'Private library')
})

test('batch shelf removal persists selected source favorites and syncs their removals', async () => {
  const transport = transportFixture()
  const fixture = engineFixture(transport.WriterWebDav)
  const a = await readingDevice(fixture, A, new Map(), true)
  const b = await readingDevice(fixture, B, new Map(), true)
  const left = a.coldShelf()
  const books = ['first', 'second', 'retained'].map(work => shelfComic('org.example.source', work))
  for (const book of books) a.persistence.upsertComicAndPersistLibraryStore(left.shelf, left.service, book)
  for (const device of [a, b]) {
    await device.engine.testConnection(transport.draft)
    await device.engine.confirm((await device.engine.prepare(transport.draft, ['shelf'])).token, [])
  }
  const ids = books.slice(0, 2).map(book => book.id)
  await assert.rejects(a.persistence.removeComicsAndPersistLibraryStore(left.shelf,
    { databaseForEdits: () => ({ async removeLocalWorks() { throw Error('disk full') } }) }, ids), /disk full/)
  assert.ok(ids.every(id => left.shelf.getComic(id)))
  assert.deepEqual(Array.from(await a.persistence.removeComicsAndPersistLibraryStore(left.shelf, left.service, ids)), ids)
  await a.runtime.libraryEdits
  await a.engine.syncNow()
  await b.engine.syncNow()
  const right = b.coldShelf().shelf
  assert.ok(ids.every(id => right.getComic(id) === undefined))
  assert.ok(right.getComic(books[2].id))
})

test('a writer keeps its original shelf shards while publishing new source books after upgrade', async () => {
  const f = transportFixture()
  const writer = new f.WriterWebDav(f.draft, [], undefined, A)
  const old = shelfComic('com.xkcd.zh.koma', 'xkcd:zh')
  const oldKey = data.syncKey(['book', old.sourceRuntimeId, old.remoteResourceId])
  const oldShard = dataset('shelf', oldKey, A, JSON.stringify({ title: 'xkcd', sourceName: 'xkcd 中文', sourceVersion: '0.1.7' }))
  for (const object of oldShard.objects) await writer.storeObject(object, noop)
  await writer.publish(manifest(writer.spaceId(), [oldShard.ref]), '', noop, noop, ['shelf'])
  const device = await readingDevice(engineFixture(f.WriterWebDav), A, new Map(), true)
  const connect = async row => {
    await row.engine.testConnection(f.draft)
    await row.engine.confirm((await row.engine.prepare(f.draft, ['shelf'])).token, [])
  }
  await connect(device)
  const local = device.coldShelf()
  assert.equal(local.shelf.getComic(old.id).title, 'xkcd')
  const added = shelfComic('com.example.public', 'new')
  device.persistence.upsertComicAndPersistLibraryStore(local.shelf, local.service, added)
  await device.runtime.libraryEdits
  await device.engine.syncNow()
  const receipt = await new f.WriterWebDav(f.draft, [], undefined, A).readManifest(noop)
  assert.deepEqual(receipt.own.datasets.find(item => item.id === 'shelf'), oldShard.ref)
  assert.ok(receipt.own.datasets.some(item => item.id === data.SYNC_SHELF_CATALOG_DATASET))
  const other = await readingDevice(engineFixture(f.WriterWebDav), B, new Map(), true)
  await connect(other)
  assert.deepEqual(other.coldShelf().shelf.listComics().map(book => book.id).sort(), [old.id, added.id].sort())
})

test('saved history and live page turns from other sources reach a fresh reader without a source request', async () => {
  const f = transportFixture()
  const fixture = engineFixture(f.WriterWebDav)
  const publicId = 'com.webtoons.zh-hant.koma'
  const loginId = 'org.example.login-required'
  const enabled = { enabled: true, version: '7.0.1', name: 'Login source' }
  const installedOnB = new Map()
  const a = await readingDevice(fixture, A, new Map([[loginId, enabled]]))
  const b = await readingDevice(fixture, B, installedOnB)
  const work = 'webtoon:1860'
  const chapter = 'chapter:webtoons:zh-Hant:/zh-hant/title/viewer?title_no=1860&episode_no=15'
  const previousChapter = chapter.replace('episode_no=15', 'episode_no=14')
  const publicComic = publicId + ':' + work
  const publicUrl = 'https://www.webtoons.com/zh-hant/title/list?title_no=1860'
  const publicCover = 'https://images.example.test/covers/1860.jpg?width=300'
  const save = (reader, comicId, chapterId, pageIndex, totalPages, updatedAt) => reader.saveProgress({
    comicId, chapterId, pageIndex, totalPages, updatedAt, progressRatio: (pageIndex + 1) / totalPages, completed: false,
  })
  save(a.reader, publicComic, previousChapter, 2, 9, 100)
  save(a.reader, publicComic, chapter, 5, 11, 200)
  a.reader.saveSourceHistory({ comicId: publicComic, sourceId: publicId, mangaId: work, title: '普通書源',
    sourceName: 'WEBTOON', chapterId: chapter, chapterTitle: '第 15 話', mangaUrl: publicUrl, coverUri: publicCover })
  const removedWork = 'webtoon:cleared-history'
  const removedComic = publicId + ':' + removedWork
  save(a.reader, removedComic, previousChapter, 4, 10, 100)
  a.reader.saveSourceHistory({ comicId: removedComic, sourceId: publicId, mangaId: removedWork, title: 'Cleared history',
    chapterId: previousChapter })
  assert.equal(a.reader.removeHistoryEntries([removedComic]), true)
  assert.equal(a.reader.flush(), true)
  const connect = async device => {
    await device.engine.testConnection(f.draft)
    await device.engine.confirm((await device.engine.prepare(f.draft, ['reading'])).token, [])
  }
  await connect(a)
  await connect(b)
  const reviewSnapshot = await a.owner.snapshot('reading', true)
  const ordinarySnapshot = await a.owner.snapshot('reading', true, undefined, undefined, false)
  for (const field of ['values', 'revision', 'skipped', 'readingHistoryKeys', 'protectedKeys']) {
    assert.deepEqual(ordinarySnapshot[field], reviewSnapshot[field])
  }
  let cold = b.coldReader()
  assert.equal(cold.getSourceHistory(publicComic).mangaUrl, publicUrl)
  assert.equal(cold.getSourceHistory(publicComic).coverUri, publicCover)
  const publishedReader = new f.WriterWebDav(f.draft, [], undefined, A)
  const head = (await publishedReader.readManifest(noop)).own
  const coverRef = head.datasets.find(row => row.id === 'reading-cover-records')
  const readingRef = head.datasets.find(row => row.id === data.SYNC_READING_DATASET)
  assert.ok(coverRef && readingRef)
  for (const ref of readingRef.shards) {
    const body = await publishedReader.readObject(ref, noop)
    assert.equal(body.includes(publicCover), false)
  }
  assert.equal(cold.getProgress(publicComic).updatedAt, a.reader.getProgress(publicComic).updatedAt)
  assert.equal(cold.getProgress(publicComic).pageIndex, 5)
  assert.equal(cold.getChapterProgress(publicComic, previousChapter).pageIndex, 2)
  assert.equal(cold.getSourceHistory(removedComic), undefined)
  assert.equal(cold.getChapterProgress(removedComic, previousChapter).pageIndex, 4)
  // The previous app could save a page without a capture when its gate rejected the source.
  save(a.reader, publicComic, chapter, 7, 11, 250)
  assert.equal(a.reader.flush(), true)
  await a.engine.syncNow()
  await b.engine.syncNow()
  assert.equal(b.coldReader().getChapterProgress(publicComic, chapter).pageIndex, 7)
  const loginWork = loginId + ':work-77'
  const loginChapter = 'chapter:work-77:2#第 2 話'
  const request = { comicId: loginWork, sourceId: loginId, mangaId: loginWork, chapterId: loginChapter,
    chapterIds: [loginChapter], chapterTitles: ['第 2 話'], title: 'Login work',
    mangaUrl: 'https://login.invalid/77?%2574oken=credential-sentinel' }
  assert.equal(a.runtime.openReading(request), 'ready')
  save(a.reader, loginWork, loginChapter, 6, 13, 300)
  const observe = a.reader.observedDeviceSyncActions
  a.reader.observedDeviceSyncActions = () => { throw Error('outbox unavailable') }
  a.runtime.observeReading(a.reader.getProgress(loginWork))
  assert.deepEqual(a.runtime.stagePositions([a.reader.getProgress(loginWork)]), [],
    'An unreadable outbox cannot be treated as an empty set of observed actions')
  a.reader.observedDeviceSyncActions = observe
  a.runtime.observeReading(a.reader.getProgress(loginWork))
  assert.equal(a.reader.flush(), true)
  assert.ok(a.reader.pendingDeviceSyncPositions().some(pos => pos.comicId === loginWork && pos.page === 6),
    'Reading the same page again after recovery must capture that turn')
  await a.runtime.recordPositions()
  await a.engine.syncNow()
  await b.engine.syncNow()
  cold = b.coldReader()
  assert.equal(cold.getSourceHistory(loginWork).chapterId, loginChapter)
  assert.equal(cold.getSourceHistory(loginWork).mangaUrl, undefined)
  assert.equal(cold.getChapterProgress(loginWork, loginChapter).pageIndex, 6)
  assert.equal(cold.openPageIndex({ comicId: loginWork, chapterId: loginChapter, totalPages: 13, pageUris: [] }, 'resume'), 6)
  assert.equal(b.runtime.openReading(request), 'missing')
  installedOnB.set(loginId, enabled)
  assert.equal(b.runtime.openReading(request), 'ready')
  assert.equal(b.runtime.validateReadingPages(loginWork, loginChapter, 13), true)
  assert.equal(b.runtime.validateReadingPages(loginWork, loginChapter, 12), false)
  assert.ok([...f.files.values()].every(body => !body.includes('credential-sentinel')))
  const puts = f.trace.filter(row => row.method === 'PUT').length
  await b.engine.syncNow()
  assert.equal(f.trace.filter(row => row.method === 'PUT').length, puts, 'receiving reading progress must not reupload it')
  assert.equal(a.reader.removeHistoryEntries([loginWork]), true)
  await a.runtime.recordPositions()
  await a.engine.syncNow()
  await b.engine.syncNow()
  assert.equal(b.coldReader().getSourceHistory(loginWork), undefined)
  assert.equal(b.coldReader().getChapterProgress(loginWork, loginChapter).pageIndex, 6, 'removing history keeps the saved chapter position')
  const send = async () => {
    await a.runtime.recordPositions()
    await a.engine.syncNow()
    await b.engine.syncNow()
  }
  assert.equal(a.reader.commitChapterBookmark(publicComic, chapter, true), true)
  assert.equal(a.reader.commitChapterReadStates([{ comicId: publicComic, chapterId: chapter, isRead: true }]).committed, true)
  await send()
  assert.equal(b.coldReader().isChapterRead(publicComic, chapter), true)
  assert.equal(a.reader.commitChapterReadStates([{ comicId: publicComic, chapterId: previousChapter, isRead: false }]).committed, true)
  await send()
  assert.equal(b.coldReader().getChapterProgress(publicComic, previousChapter).pageIndex, 0, 'unread means page one')
  assert.equal(a.reader.removeHistoryEntries([publicComic], false, 'erase'), true)
  await send()
  await b.engine.syncNow()
  for (const side of [a, b]) {
    const state = side.coldReader()
    assert.equal(state.getProgress(publicComic), undefined)
    assert.equal(state.lastChapterProgress(publicComic), undefined, 'erasure must not recreate a first-page resume')
    assert.equal(state.isChapterRead(publicComic, chapter), false)
    assert.equal(state.isChapterBookmarked(publicComic, chapter), true)
    assert.equal(state.lastChapterProgress(loginWork).pageIndex, 6, 'a previously dismissed book is unaffected')
  }
})

test('opaque chapter identities and ordinary titles are preserved across devices', async () => {
  const transport = transportFixture()
  const fixture = engineFixture(transport.WriterWebDav)
  const sourceId = 'org.example.source'
  const work = 'work?key=series-123'
  const chapter = 'chapter?key=chapter-456'
  const comicId = sourceId + ':' + work
  const a = await readingDevice(fixture, A, new Map([[sourceId, { enabled: true, name: 'Example' }]]))
  const b = await readingDevice(fixture, B, new Map())
  a.reader.saveProgress({ comicId, chapterId: chapter, pageIndex: 4, totalPages: 11,
    updatedAt: 200, progressRatio: 5 / 11, completed: false })
  a.reader.saveSourceHistory({ comicId, sourceId, mangaId: work, chapterId: chapter,
    title: 'Token: a story', sourceName: 'Example', chapterTitle: 'Secret: chapter one',
    coverUri: 'http://192.168.1.4:8080/covers/example.jpg' })
  assert.equal(a.reader.flush(), true)
  for (const device of [a, b]) {
    await device.engine.testConnection(transport.draft)
    await device.engine.confirm((await device.engine.prepare(transport.draft, ['reading'])).token, [])
  }
  const received = b.coldReader()
  assert.equal(received.getSourceHistory(comicId).title, 'Token: a story')
  assert.equal(received.getSourceHistory(comicId).chapterTitle, 'Secret: chapter one')
  assert.equal(received.getSourceHistory(comicId).coverUri, 'http://192.168.1.4:8080/covers/example.jpg')
  assert.equal(received.getChapterProgress(comicId, chapter).pageIndex, 4)
})

test('a local position missed by the old client survives an independent remote position on upgrade', async () => {
  const f = transportFixture()
  const fixture = engineFixture(f.WriterWebDav)
  const source = 'org.example.newly-supported'
  const key = data.syncKey(['position', source, 'work:1', 'chapter:1'])
  const a = fixture.replica(A)
  const b = fixture.replica(B)
  for (const device of [a, b]) {
    await device.engine.testConnection(f.draft)
    await device.engine.confirm((await device.engine.prepare(f.draft, ['reading'])).token, [])
  }
  const local = JSON.stringify({ page: 5, total: 11, date: 100 })
  const remote = JSON.stringify({ page: 8, total: 11, date: 200 })
  a.values.set('reading', new Map([[key, local]]))
  b.values.set('reading', new Map([[key, remote]]))
  b.engine.recordEdits('reading', [{ key, kind: 'set', value: remote }])
  await b.engine.syncNow()
  await a.engine.syncNow()
  const merged = a.engine.active().groups.find(group => group.id === 'reading').facts.find(row => row.key === key)
  assert.deepEqual(new Set(facts.syncVisibleHeads(merged).map(head => head.value)), new Set([local, remote]))
  assert.equal(a.values.get('reading').get(key), remote)
})

test('an independent old chapter does not hold the observed current chapter and recent position', async () => {
  const f = transportFixture()
  const fixture = engineFixture(f.SharedWebDav)
  const a = fixture.replica(A)
  const b = fixture.replica(B)
  const identity = ['com.example.reader', 'work:1']
  const old = data.syncKey(['position', ...identity, 'chapter:4'])
  const current = data.syncKey(['position', ...identity, 'chapter:2'])
  const recent = data.syncKey(['recent', ...identity])
  const position = (page, date) => JSON.stringify({ page, date, total: 212 })
  const recentAt = (page, date) => JSON.stringify({
    chapter: 'chapter:2', title: 'Test', sourceName: 'Test', chapterTitle: 'Chapter 2', savedPage: page, date,
  })
  const save = (device, changes) => {
    const local = device.values.get('reading') ?? new Map()
    device.values.set('reading', local)
    for (const [key, value] of changes) local.set(key, value)
    device.engine.recordEdits('reading', changes.map(([key, value]) => ({ key, value, kind: 'set' })))
  }
  for (const device of [a, b]) {
    await device.engine.testConnection(f.draft)
    await device.engine.confirm((await device.engine.prepare(f.draft, ['reading'])).token, [])
  }
  save(b, [[current, position(119, 100)], [recent, recentAt(119, 100)]])
  await b.engine.syncNow()
  await a.engine.syncNow()
  assert.equal(a.values.get('reading').get(current), position(119, 100))
  save(a, [[old, position(27, 150)]])
  save(b, [[old, position(57, 200)]])
  await b.engine.syncNow()
  save(a, [[current, position(57, 300)], [recent, recentAt(57, 300)]])
  await a.engine.syncNow()
  await b.engine.syncNow()
  assert.equal(a.values.get('reading').get(old), position(27, 150))
  assert.equal(b.values.get('reading').get(old), position(57, 200))
  assert.equal(b.values.get('reading').get(current), position(57, 300))
  assert.equal(b.values.get('reading').get(recent), recentAt(57, 300))
  const group = a.engine.active().groups.find(row => row.id === 'reading')
  assert.ok(group.deferred.includes(old))
  assert.ok(!group.deferred.includes(current) && !group.deferred.includes(recent))
})

test('shared sync migrates live legacy data, removes obsolete files, and updates one bucket', async () => {
  const f = transportFixture()
  const cached = new Map()
  const device = engineFixture(f.SharedWebDav, {
    async read(_scope, _group, id, ref) { return cached.get(id + ':' + ref.hash) },
    async write(_scope, _group, id, ref, body) { cached.set(id + ':' + ref.hash, body) },
  }).replica(A)
  const other = engineFixture(f.SharedWebDav).replica(B)
  const old = await new f.WriterWebDav(f.draft, [], undefined, A).readManifest(noop)
  const space = old.manifest?.space ?? new f.WriterWebDav(f.draft, [], undefined, A).spaceId()
  const legacy = wire.buildSyncDataset(data.SYNC_READER_SETTINGS_DATASET, [
    facts.applySyncEdit(facts.emptySyncFact(pageNumber), { version: { replica: B, sequence: 1 }, observed: [], kind: 'set', value: 'false' }),
  ], 1, undefined, data.syncBucketKey)
  const position = data.syncKey(['position', 'test.sync.source', 'work', 'chapter'])
  const oldPage = JSON.stringify({ page: 5, total: 9, pageTable: 'a'.repeat(64) })
  const reading = dataset(data.SYNC_READING_DATASET, position, C, oldPage)
  for (const object of legacy.objects.concat(reading.objects)) f.seedObject(object)
  f.seedCommit({ ...wire.newSyncManifest(space), revision: 1, datasets: [legacy.ref, reading.ref] })
  for (let i = 0; i < 1000; i++) f.files.set(f.root + 'object-1-' + i.toString(16).padStart(64, '0') + '.json', '{}')
  f.files.set(f.draft.directory + '/unrelated.json', 'untouched')
  const connect = async (row, contents) => {
    await row.engine.testConnection(f.draft)
    const preview = await row.engine.prepare(f.draft, contents)
    await row.engine.confirm(preview.token, [])
  }
  await connect(device, ['reader-settings'])
  const shared = f.sharedRoot
  const headPath = shared + 'heads/'
  const headFiles = () => [...f.files.keys()].filter(name => name.startsWith(headPath))
  const reader = new f.SharedWebDav(f.draft)
  for (let attempt = 0; attempt < 100 && (f.directories.has(f.root) ||
    (await reader.readSharedHead(noop)).manifest?.legacyMigration); attempt++) await new Promise(setImmediate)
  assert.equal(device.values.get('reader-settings').get(pageNumber), 'false')
  assert.equal(device.values.has('reading'), false)
  assert.equal([...f.files.keys()].filter(name => name.startsWith(f.root)).length, 0)
  assert.equal(f.files.get(f.draft.directory + '/unrelated.json'), 'untouched')
  await connect(other, ['reader-settings', 'reading'])
  assert.equal(other.values.get('reader-settings').get(pageNumber), 'false')
  assert.equal(other.values.get('reading').get(position), oldPage)
  for (const value of ['true', 'false', 'true']) {
    f.trace.length = 0
    device.values.get('reader-settings').set(pageNumber, value)
    await device.engine.syncNow()
    assert.equal(f.trace.filter(row => row.method === 'PUT').length, 2)
    assert.ok(f.trace.every(row => row.address.startsWith(shared)))
    assert.equal(headFiles().length, 1)
  }
  await other.engine.syncNow()
  assert.equal(other.values.get('reader-settings').get(pageNumber), 'true')
  // Delay the first writer after its final base check. The second writer
  // commits against the same base and succeeds before the first PUT arrives.
  let waiting
  let release
  const firstSent = new Promise(resolve => { waiting = resolve })
  const gate = new Promise(resolve => { release = resolve })
  let blocked = false
  f.onRequest(async (method, address) => {
    if (method !== 'PUT' || !address.startsWith(headPath) || blocked) return
    blocked = true
    waiting()
    await gate
  })
  device.values.get('reader-settings').set(pageNumber, 'false')
  other.values.get('reader-settings').set(animation, 'false')
  const first = device.engine.syncNow()
  await firstSent
  try { await other.engine.syncNow() } finally { release() }
  await first
  f.onRequest(async () => {})
  assert.equal(headFiles().length, 2)
  const concurrent = await reader.readSharedHead(noop)
  for (const dataset of concurrent.manifest.datasets.concat(concurrent.manifest.alternatives ?? [])) {
    for (const shard of dataset.shards) await reader.readSharedObject(dataset.id, shard, noop)
  }
  await device.restart().syncNow()
  await other.engine.syncNow()
  assert.equal(other.values.get('reader-settings').get(pageNumber), 'false')
  assert.equal(device.values.get('reader-settings').get(animation), 'false')
  assert.equal(other.values.get('reading').get(position), oldPage)
  assert.equal(headFiles().length, 1)

  const blobs = () => [...f.files.keys()].filter(name => name.startsWith(shared) && !name.startsWith(headPath))
  assert.ok(blobs().length > 2)
  const clock = global.performance
  try {
    global.performance = { now: () => clock.now() + 121000 }
    reader.scheduleSharedCollection(noop)
    for (let attempt = 0; attempt < 20; attempt++) await new Promise(setImmediate)
    assert.ok(blobs().length > 2)
    global.performance = { now: () => clock.now() + 242000 }
    reader.scheduleSharedCollection(noop)
    for (let attempt = 0; attempt < 100 && blobs().length > 2; attempt++) await new Promise(setImmediate)
    assert.equal(blobs().length, 2)
  } finally { global.performance = clock }
})

test('a captured page turn updates one verified leaf and a peer edit restores full reconciliation', async () => {
  const f = transportFixture()
  const fixture = engineFixture(f.SharedWebDav)
  const source = 'test.sync.source'
  const work = 'serial'
  const chapter = 'chapter'
  const position = data.syncKey(['position', source, work, chapter])
  const recent = data.syncKey(['recent', source, work])
  const readingId = data.SYNC_READING_DATASET
  let other = 'other'
  while (wire.sharedSyncRootBucket(readingId, data.syncKey([source, other])) ===
    wire.sharedSyncRootBucket(readingId, data.syncKey([source, work]))) other += '-next'
  const unrelated = data.syncKey(['position', source, other, chapter])
  const conflict = data.syncKey(['position', source, work, 'older-chapter'])
  const page = index => JSON.stringify({ page: index, total: 20, date: 1000 + index })
  const history = index => JSON.stringify(data.syncReadingRecent(source, chapter, 1000 + index, 'Serial',
    'Source', 'Chapter', index))
  const a = fixture.replica(A, [['reading', new Map([[position, page(1)], [recent, history(1)], [unrelated, page(5)]])]])
  const b = fixture.replica(B)
  for (const device of [a, b]) {
    await device.engine.testConnection(f.draft)
    const preview = await device.engine.prepare(f.draft, ['reading', 'reader-settings'])
    await device.engine.confirm(preview.token, [])
  }
  for (const [device, index] of [[a, 9], [b, 10]]) {
    device.values.get('reading').set(conflict, page(index))
    device.engine.recordEdits('reading', [{ key: conflict, value: page(index), kind: 'set' }])
  }
  await b.engine.syncNow()
  await a.engine.syncNow()
  const previous = a.engine.active().groups.find(row => row.id === 'reading')
  assert.ok(previous.deferred.includes(conflict))
  assert.equal(previous.pending.length, 1)
  let snapshots = 0
  a.snapshotExtras.set('reading', { get skipped() { snapshots++; return 0 } })
  await a.engine.syncNow(true)
  assert.equal(snapshots, 0)
  assert.deepEqual(a.engine.active().groups.find(row => row.id === 'reading').pending, previous.pending)

  f.responseStatus(method => method === 'PROPFIND' ? 503 : undefined)
  await assert.rejects(a.engine.syncNow(), /sync_server_http_503/)
  f.responseStatus(() => undefined)
  await a.engine.syncNow(true)
  assert.ok(snapshots > 0)
  assert.deepEqual(a.engine.active().groups.find(row => row.id === 'reading').pending, previous.pending)
  snapshots = 0
  const provider = new f.SharedWebDav(f.draft, [], undefined, A)
  const before = await provider.readSharedHead(noop)
  const traceStart = f.trace.length
  const turn = async index => {
    const edits = [[position, page(index)], [recent, history(index)]].map(([key, value]) => ({ key, value, kind: 'set' }))
    for (const {key, value} of edits) a.values.get('reading').set(key, value)
    const version = await a.engine.recordReadingEdits(edits, { key: position, id: String(index) }, noop)
    await a.engine.syncNow(false, { versions: [version], isCurrent: () => true })
  }
  await turn(2)
  assert.equal(a.engine.lastRoundWasPageDelta, true)
  assert.equal(snapshots, 0)
  const trace = f.trace.slice(traceStart)
  assert.equal(trace.filter(row => row.method === 'PUT' && row.address.includes(readingId)).length, 1)
  const next = await provider.readSharedHead(noop)
  const untouched = wire.sharedSyncRootBucket(readingId, data.syncKey([source, other]))
  const ref = head => head.manifest.datasets.find(row => row.id === readingId).shards.find(shard => shard.bucket === untouched)
  assert.deepEqual(ref(next), ref(before))
  assert.deepEqual(a.engine.active().groups.find(row => row.id === 'reading').pending, previous.pending)
  assert.equal(a.values.get('reading').get(conflict), page(9))
  await b.engine.syncNow()
  assert.equal(b.values.get('reading').get(position), page(2))
  assert.equal(b.values.get('reading').get(recent), history(2))
  assert.equal(b.values.get('reading').get(unrelated), page(5))
  assert.equal(b.values.get('reading').get(conflict), page(10))

  b.values.get('reading').set(unrelated, page(6))
  await b.engine.syncNow()
  await turn(3)
  assert.equal(a.engine.lastRoundWasPageDelta, false)
  assert.ok(snapshots > 0)
  assert.equal(a.values.get('reading').get(unrelated), page(6))

  let interruptedHead
  let laterVersion
  f.onRequest(async (method, address) => {
    if (method === 'PUT' && address.startsWith(f.sharedRoot + 'heads/') && interruptedHead === undefined) {
      interruptedHead = address
      const edits = [[position, page(5)], [recent, history(5)]].map(([key, value]) => ({ key, value, kind: 'set' }))
      for (const { key, value } of edits) a.values.get('reading').set(key, value)
      laterVersion = a.engine.recordEdits('reading', edits)
    }
    if (method === 'GET' && address === interruptedHead) throw Object.assign(new Error('reply lost'), { code: 2300007 })
  })
  await assert.rejects(turn(4), /sync_remote_result_unknown/)
  f.onRequest(async () => {})
  assert.ok(a.store.load().intent?.pageDeltaCounter < laterVersion.sequence)
  const restarted = a.restart()
  await restarted.recoverOnForeground()
  assert.equal(a.store.load().intent, undefined)
  assert.equal(restarted.knownReadingValue(position), page(5))
  assert.ok(restarted.readingWritePending(laterVersion))
  await restarted.syncNow()
  await b.engine.syncNow()
  assert.equal(b.values.get('reading').get(position), page(5))
})

test('reconciliation splits a repeatedly written reading leaf and the next page uploads only small shards', async () => {
  const f = transportFixture()
  const fixture = engineFixture(f.SharedWebDav)
  const dataset = data.SYNC_READING_DATASET
  const source = 'test.sync.source'
  const work = 'long-serial'
  const chapter = 'current'
  const position = data.syncKey(['position', source, work, chapter])
  const recent = data.syncKey(['recent', source, work])
  const page = index => JSON.stringify({ page: index, total: 20, date: 1000 + index })
  const history = index => JSON.stringify(data.syncReadingRecent(source, chapter, 1000 + index, 'Serial',
    'Source', 'Current chapter', index))
  const reading = new Map([[position, page(1)], [recent, history(1)]])
  for (let index = 0; index < 900; index++) {
    reading.set(data.syncKey(['position', source, work, 'chapter-' + index + '-'.padEnd(240, 'x')]), page(1))
  }
  const root = wire.sharedSyncRootBucket(dataset, data.syncBucketKey(position))
  let other = 'other'
  while (wire.sharedSyncRootBucket(dataset, data.syncKey([source, other])) === root) other += '-next'
  const untouched = data.syncKey(['position', source, other, chapter])
  reading.set(untouched, page(7))
  const a = fixture.replica(A, [['reading', reading]])
  const b = fixture.replica(B)
  await a.engine.testConnection(f.draft)
  await a.engine.confirm((await a.engine.prepare(f.draft, ['reading'])).token, [])
  await a.engine.syncNow()
  const provider = new f.SharedWebDav(f.draft, [], undefined, A)
  const shards = async () => (await provider.readSharedHead(noop)).manifest.datasets.find(ref => ref.id === dataset).shards
  const turn = async index => {
    const edits = [[position, page(index)], [recent, history(index)]].map(([key, value]) => ({ key, value, kind: 'set' }))
    for (const { key, value } of edits) reading.set(key, value)
    const version = await a.engine.recordReadingEdits(edits, { key: position, id: String(index) }, noop)
    await a.engine.syncNow(false, { versions: [version], isCurrent: () => true })
    assert.equal(a.engine.lastRoundWasPageDelta, true)
  }
  const before = await shards()
  const large = before.find(ref => ref.bucket === root)
  const otherRef = before.find(ref => ref.bucket !== root)
  assert.ok(large.bytes > wire.SYNC_READING_HOT_SHARD_BYTES)
  for (const index of [2, 3, 4]) await turn(index)
  const stillLarge = await shards()
  assert.deepEqual(stillLarge.map(ref => ref.bucket), before.map(ref => ref.bucket))
  await a.engine.syncNow()
  assert.deepEqual(await shards(), stillLarge)
  const automaticReconcile = () => a.engine.syncNow(false, { versions: [], isCurrent: () => true })
  let childWrites = 0
  f.responseStatus((method, address) => {
    if (method === 'PUT' && address.includes(dataset + '-' + root + '-') && ++childWrites > 1) return 503
  })
  await assert.rejects(automaticReconcile(), /sync_remote_result_unknown/)
  f.responseStatus(() => undefined)
  assert.ok(childWrites > 1)
  assert.deepEqual(await shards(), stillLarge)

  // A failed optional split leaves the old layout usable. Only more
  // confirmed page writes can make that leaf eligible again.
  await automaticReconcile()
  assert.deepEqual(await shards(), stillLarge)
  for (const index of [5, 6, 7]) await turn(index)
  await automaticReconcile()
  const after = await shards()
  assert.deepEqual(after.find(ref => ref.bucket === otherRef.bucket), otherRef)
  assert.ok(after.filter(ref => ref.bucket.startsWith(root + '-')).length > 1)
  assert.ok(!after.some(ref => ref.bucket === root))
  const beforeNext = f.trace.length
  await turn(8)
  const writes = f.trace.slice(beforeNext).filter(row => row.method === 'PUT' && row.address.includes(dataset))
  assert.ok(writes.length > 0 && writes.length <= 2)
  assert.ok(writes.reduce((sum, row) => sum + Buffer.byteLength(row.body), 0) < large.bytes / 2)
  const next = await shards()
  await b.engine.testConnection(f.draft)
  await b.engine.confirm((await b.engine.prepare(f.draft, ['reading'])).token, [])
  await b.engine.syncNow()
  assert.deepEqual(await shards(), next)
  assert.equal(b.values.get('reading').size, reading.size)
  assert.equal(b.values.get('reading').get(position), page(8))
  assert.equal(b.values.get('reading').get(untouched), page(7))
})

test('idle probes skip local snapshots after publishing an exact shared receipt', async () => {
  const f = transportFixture('https://local-fixture.invalid/applied-receipt')
  const { replica } = engineFixture(f.SharedWebDav)
  const source = 'org.example.source'
  const key = data.syncKey(['position', source, 'work', 'chapter'])
  const otherKey = data.syncKey(['position', source, 'other-work', 'chapter'])
  const value = JSON.stringify({ page: 2, total: 8, date: 2000 })
  const a = replica(A, [['reading', new Map([[key, value]])]])
  const b = replica(B)
  for (const device of [a, b]) {
    device.engine.setSelection(['reading'])
    await device.engine.saveConfiguration(f.draft)
    device.engine.setEnabled(true)
  }
  await a.engine.syncNow()
  let snapshots = 0
  a.snapshotExtras.set('reading', { get skipped() { snapshots++; return 0 } })
  await a.engine.syncNow(true)
  assert.equal(snapshots, 0)
  await a.engine.syncNow()
  assert.ok(snapshots > 0)
  snapshots = 0
  await b.engine.syncNow()
  b.values.get('reading').set(otherKey, value)
  b.engine.recordEdits('reading', [{ key: otherKey, kind: 'set', value }])
  await b.engine.syncNow()
  await a.engine.syncNow(true)
  assert.ok(snapshots > 0)
  assert.equal(a.values.get('reading').get(otherKey), value)

  snapshots = 0
  const newPosition = JSON.stringify({ page: 3, total: 8, date: 3000 })
  a.values.get('reading').set(otherKey, newPosition)
  a.engine.recordEdits('reading', [{ key: otherKey, kind: 'set', value: newPosition }])
  await a.engine.syncNow(true)
  assert.ok(snapshots > 0)
  await b.engine.syncNow()
  assert.equal(b.values.get('reading').get(otherKey), newPosition)
})

test('automatic shared sync repairs missing and damaged objects from exact cached bytes', async () => {
  let now = 1
  const f = transportFixture('https://local-fixture.invalid/automatic-repair', () => now)
  const cached = new Map()
  const cacheKey = (scope, group, id, ref) => JSON.stringify([scope, group, id, ref.hash])
  const cachePort = {
    async read(scope, group, id, ref) { return cached.get(cacheKey(scope, group, id, ref)) },
    async write(scope, group, id, ref, body) { cached.set(cacheKey(scope, group, id, ref), body) },
  }
  const position = data.syncKey(['position', 'org.example.source', 'work', 'chapter'])
  const chapterPage = JSON.stringify({ page: 1, total: 8 })
  const book = data.syncKey(['book', 'org.example.source', 'work'])
  const label = JSON.stringify({ title: 'Shelf work', sourceName: 'Source' })
  const holder = engineFixture(f.SharedWebDav, cachePort).replica(A, [
    ['shelf', new Map([[book, label]])],
    ['reading', new Map([[position, chapterPage]])],
    ['reader-settings', new Map([[pageNumber, 'false']])],
  ])
  holder.engine.setSelection(['shelf', 'reading', 'reader-settings'])
  await holder.engine.saveConfiguration(f.draft)
  holder.engine.setEnabled(true)
  await holder.engine.syncNow()
  holder.engine.setSelection(['shelf', 'reader-settings'])
  await holder.engine.syncNow()

  const provider = new f.SharedWebDav(f.draft)
  const remote = await provider.readSharedHead(noop)
  const locate = id => {
    const ref = remote.manifest.datasets.find(row => row.id === id).shards[0]
    const address = f.sharedRoot + id + '-' + ref.bucket + '-' + ref.hash + '-' + ref.immutable + '.json'
    const body = f.files.get(address)
    assert.equal(wire.syncDigest(body), ref.hash)
    return { address, ref, body }
  }
  const shelf = locate(data.SYNC_SHELF_CATALOG_DATASET)
  const preferences = locate(data.SYNC_READER_SETTINGS_DATASET)
  const reading = locate(data.SYNC_READING_DATASET)
  const preferencesCache = cacheKey(provider.cacheScope(), 'reader-settings', data.SYNC_READER_SETTINGS_DATASET, preferences.ref)
  const invalid = 'x'.repeat(preferences.ref.bytes)
  assert.equal(cached.get(preferencesCache), preferences.body)
  cached.set(preferencesCache, invalid)
  f.files.delete(shelf.address)
  f.files.delete(reading.address)
  f.files.set(preferences.address, invalid)

  const receiver = engineFixture(f.SharedWebDav).replica(B)
  receiver.engine.setSelection(['shelf', 'reader-settings'])
  await receiver.engine.saveConfiguration(f.draft)
  receiver.engine.setEnabled(true)
  await assert.rejects(receiver.engine.syncNow(), /sync_shard_missing/)

  const writes = () => f.trace.filter(entry => entry.method === 'PUT')
  const drain = async () => { for (let i = 0; i < 80; i++) await new Promise(setImmediate) }
  f.trace.length = 0
  await holder.engine.syncNow(true)
  assert.deepEqual(f.trace.map(entry => entry.method), ['PROPFIND'])
  now += 60001
  await holder.engine.syncNow(true)
  await drain()
  assert.deepEqual(writes().map(entry => [entry.address, entry.body]), [[shelf.address, shelf.body]])
  assert.equal(f.files.get(preferences.address), invalid)

  cached.set(preferencesCache, preferences.body)
  now += 60001
  await holder.engine.syncNow(true)
  await drain()
  assert.deepEqual(writes().map(entry => [entry.address, entry.body]), [
    [shelf.address, shelf.body], [preferences.address, preferences.body],
  ])
  assert.equal(f.files.has(reading.address), false)
  assert.equal((await provider.readSharedHead(noop)).hash, remote.hash)
  await receiver.engine.syncNow()
  assert.equal(receiver.values.get('shelf').get(book), label)
  assert.equal(receiver.values.get('reader-settings').get(pageNumber), 'false')

  // An independent device publishes a newer shelf after the probe starts.
  // The old immutable address must never be restored once that newer head
  // has stopped referencing it.
  f.trace.length = 0
  f.files.delete(shelf.address)
  const changed = JSON.stringify({ title: 'Updated shelf work', sourceName: 'Source' })
  let replaced = false
  f.onRequest(async (method, address) => {
    if (method !== 'GET' || address !== shelf.address || replaced) return
    replaced = true
    receiver.values.get('shelf').set(book, changed)
    receiver.engine.recordEdits('shelf', [{ key: book, kind: 'set', value: changed }])
    await receiver.engine.syncNow()
  })
  now += 60001
  await holder.engine.syncNow(true)
  await drain()
  assert.equal(replaced, true)
  assert.equal(writes().some(entry => entry.address === shelf.address), false)
  assert.equal(f.files.has(shelf.address), false)
  assert.notEqual((await provider.readSharedHead(noop)).hash, remote.hash)
})

test('independent writer publications receive chapter and page without shared conditional writes', async () => {
  const f = transportFixture()
  const fixture = engineFixture(f.WriterWebDav)
  const a = fixture.replica(A)
  const b = fixture.replica(B)
  const source = 'org.mangadex.koma'
  const work = 'mdx:11111111-1111-1111-1111-111111111111'
  const chapter = 'ch:22222222-2222-2222-2222-222222222222'
  const recent = data.syncKey(['recent', source, work])
  const position = data.syncKey(['position', source, work, chapter])
  const chapterValue = JSON.stringify({ title: 'Public work', sourceName: 'MangaDex', sourceVersion: '0.1.25',
    chapter, chapterTitle: 'Chapter', date: 123 })
  const pageValue = JSON.stringify({ page: 5, total: 9, pageTable: 'a'.repeat(64) })
  const connect = async replica => {
    await replica.engine.testConnection(f.draft)
    const preview = await replica.engine.prepare(f.draft, ['reading', 'reader-settings'])
    await replica.engine.confirm(preview.token, [])
  }
  await connect(a)
  await connect(b)
  a.values.get('reading').set(recent, chapterValue)
  a.values.get('reading').set(position, pageValue)
  a.engine.recordEdits('reading', [{ key: recent, kind: 'set', value: chapterValue },
    { key: position, kind: 'set', value: pageValue }])
  b.values.get('reader-settings').set(pageNumber, 'false')
  await Promise.all([a.engine.syncNow(), b.engine.syncNow()])
  await b.engine.syncNow()
  assert.equal(b.values.get('reading').get(recent), chapterValue)
  assert.equal(b.values.get('reading').get(position), pageValue)
  await a.engine.syncNow()
  assert.equal(a.values.get('reader-settings').get(pageNumber), 'false')
  const own = await new f.WriterWebDav(f.draft, [], undefined, B).readManifest(noop)
  assert.equal(own.own.datasets.some(row => row.id === data.SYNC_READING_DATASET), false)
  assert.equal(f.trace.some(row => row.method === 'PUT' &&
    ('If-Match' in row.headers || 'If-None-Match' in row.headers)), false)
  assert.equal(f.trace.some(row => row.method === 'PUT' && journal.SYNC_COMMIT_NAME.test(row.address.slice(f.root.length))), false)
})

test('a missing submitted shard is replanned automatically without losing reading progress', async () => {
  const f = transportFixture()
  const oldWriter = new f.WriterWebDav(f.draft, [], undefined, C)
  const legacy = dataset('reading', data.syncKey(['position', 'com.xkcd.zh.koma', 'xkcd:zh', 'xkcdch:zh:1']),
    C, JSON.stringify({ page: 1, total: 3, pageTable: 'a'.repeat(64) }))
  for (const object of legacy.objects) await oldWriter.storeObject(object, noop)
  await oldWriter.publish(manifest(oldWriter.spaceId(), [legacy.ref]), '', noop, noop, ['reading'])
  const writer = engineFixture(f.WriterWebDav).replica(A)
  await writer.engine.testConnection(f.draft)
  await writer.engine.confirm((await writer.engine.prepare(f.draft, ['reading'])).token, [])
  const key = data.syncKey(['position', 'org.example.login-required', 'work:77', 'chapter:77:2'])
  const value = JSON.stringify({ page: 5, total: 9, date: 123 })
  writer.values.get('reading').set(key, value)
  const version = writer.engine.recordEdits('reading', [{ key, kind: 'set', value }])
  f.faults.push('before-accept')
  await assert.rejects(writer.engine.syncNow())
  const intent = writer.store.load().intent
  assert.ok(intent?.sent)
  const shard = JSON.parse(intent.commitBody).manifest.datasets.find(row => row.id === data.SYNC_READING_DATASET).shards[0]
  const address = f.writerObject(A, shard)
  const bytes = f.files.get(address)
  assert.ok(bytes)
  f.files.delete(address)
  await writer.restart().syncNow()
  assert.equal(writer.store.load().active.groups[0].pending.length, 0)
  // The timed-out original request can still arrive after the replacement.
  // Its older revision must not roll the recovered reading position back.
  f.files.set(f.draft.directory + '/koma-device-sync-v4/' + intent.commit.substring(3), intent.commitBody)
  const reader = new f.WriterWebDav(f.draft, [], undefined, B)
  const remote = (await reader.readManifest(noop)).manifest
  assert.equal(wire.syncDatasetBranches(remote, 'reading').length, 1)
  assert.equal(wire.syncDatasetBranches(remote, data.SYNC_READING_DATASET).length, 1)
  const newRef = wire.syncDatasetBranches(remote, data.SYNC_READING_DATASET)[0].shards[0]
  const received = await reader.readObject(newRef, noop)
  assert.ok(received.includes('org.example.login-required'))
  assert.ok(received.includes('\\"page\\":5'))
  assert.ok(writer.store.load().counter >= version.sequence)
})

test('an empty next segment preserves the last complete publication on a fresh client', async () => {
  const f = transportFixture()
  const writer = new f.WriterWebDav(f.draft, [], undefined, A)
  const ref = dataset('reader-settings', pageNumber, A, 'false')
  for (const object of ref.objects) await writer.storeObject(object, noop)
  const last = manifest(writer.spaceId(), [ref.ref], 128)
  await writer.publish(last, '', noop, noop, ['reader-settings'])
  f.directories.add(f.writerRootV4 + A + '/00000000000001/')
  const reader = new f.WriterWebDav(f.draft, [], undefined, B)
  assert.equal((await reader.readManifest(noop)).manifest.revision, 128)
})

test('a broken cover shard does not stop reading or get replaced by a retry', async () => {
  const f = transportFixture()
  const fixture = engineFixture(f.WriterWebDav)
  const source = 'org.example.login-required', work = 'work:77'
  const position = data.syncKey(['position', source, work, 'chapter:77:2'])
  const cover = data.syncKey(['cover', source, work])
  const url = 'https://images.example.test/covers/77.jpg'
  const first = JSON.stringify({ page: 2, total: 9, date: 100 })
  const latest = JSON.stringify({ page: 5, total: 9, date: 200 })
  const a = fixture.replica(A, [['reading', new Map([[position, first], [cover, JSON.stringify(url)]])]])
  const b = fixture.replica(B)
  for (const device of [a, b]) {
    device.engine.setSelection(['reading'])
    await device.engine.saveConfiguration(f.draft)
    device.engine.setEnabled(true)
    await device.engine.syncNow()
  }
  const writer = new f.WriterWebDav(f.draft, [], undefined, A)
  const coverRef = (await writer.readManifest(noop)).own.datasets.find(row => row.id === 'reading-cover-records')
  const address = f.writerObject(A, coverRef.shards[0])
  const bytes = f.files.get(address)
  assert.ok(bytes)
  f.files.delete(address)
  a.values.get('reading').set(position, latest)
  a.engine.recordEdits('reading', [{ key: position, kind: 'set', value: latest }])
  f.faults.push('lost-response')
  await assert.rejects(a.engine.syncNow())
  await a.restart().syncNow()
  await b.restart().syncNow()
  assert.equal(b.values.get('reading').get(position), latest)
  assert.equal(b.values.get('reading').get(cover), JSON.stringify(url))
  assert.deepEqual((await writer.readManifest(noop)).own.datasets.find(row => row.id === coverRef.id), coverRef)
  assert.equal(f.files.has(address), false)
  f.files.set(address, bytes)
  const c = fixture.replica(C)
  c.engine.setSelection(['reading'])
  await c.engine.saveConfiguration(f.draft)
  c.engine.setEnabled(true)
  await c.engine.syncNow()
  assert.equal(c.values.get('reading').get(position), latest)
  assert.equal(c.values.get('reading').get(cover), JSON.stringify(url))
})

test('upgrading without local edits preserves legacy facts in a writer publication', async () => {
  const f = transportFixture()
  const v2 = f.provider()
  const old = dataset('reader-settings', pageNumber, A, 'false')
  for (const object of old.objects) f.seedObject(object)
  const oldName = f.seedCommit(manifest(v2.spaceId(), [old.ref]))
  const reader = engineFixture(f.WriterWebDav).replica(B)
  await reader.engine.testConnection(f.draft)
  await reader.engine.confirm((await reader.engine.prepare(f.draft, ['reader-settings'])).token, [])
  const current = await new f.WriterWebDav(f.draft, [], undefined, B).readManifest(noop)
  assert.equal(current.own.datasets[0].id, data.SYNC_READER_SETTINGS_DATASET)
  assert.equal(reader.values.get('reader-settings').get(pageNumber), 'false')
  assert.equal(f.trace.some(row => row.method === 'PUT' && journal.SYNC_COMMIT_NAME.test(row.address.slice(f.root.length))), false)
  f.files.delete(f.root + oldName)
  reader.values.get('reader-settings').set(pageNumber, 'true')
  await assert.rejects(reader.engine.syncNow(), /sync_legacy_unavailable/)
  const reopened = await new f.WriterWebDav(f.draft, reader.engine.active().frontier, undefined, B).readManifest(noop)
  assert.equal(reopened.warning, 'sync_legacy_unavailable')
  const ref = reopened.own.datasets.find(row => row.id === data.SYNC_READER_SETTINGS_DATASET)
  const values = (await Promise.all(ref.shards.map(async shard => wire.decodeSyncShard(ref.id, shard,
    await new f.WriterWebDav(f.draft, [], undefined, B).readObject(shard, noop), data.syncBucketKey)))).flat()
  assert.equal(facts.syncVisibleValue(values.find(row => row.key === pageNumber)), 'true')
})

test('connection test and first sync accept a missing old ancestor without ETag support', async () => {
  const f = transportFixture()
  f.directories.clear()
  const heads = f.sharedRoot + 'heads/'
  const legacy = f.legacy + 'manifest.json'
  f.responseStatus((method, address) => method === 'GET' && address === legacy ?
    response(409, '<?xml version="1.0"?><d:error><s:exception>AncestorsNotFound</s:exception></d:error>') : undefined)
  const replica = engineFixture(f.SharedWebDav).replica(A,
    [['reader-settings', new Map([[pageNumber, 'true']])]])
  replica.engine.setSelection(['reader-settings'])
  await replica.engine.testConnection(f.draft)
  assert.deepEqual(f.trace.filter(row => row.method === 'MKCOL').map(row => row.address),
    [f.draft.directory + '/', f.sharedRoot, heads])
  const writes = f.trace.filter(row => row.method === 'PUT').map(row => row.address)
  const probeName = writes[0]?.slice(f.sharedRoot.length)
  assert.match(probeName, /^probe-[0-9a-f-]{36}\.json$/)
  assert.deepEqual(writes, [f.sharedRoot + probeName, heads + probeName])
  assert.ok(f.trace.some(row => row.method === 'GET' && row.address === legacy))
  assert.equal(f.files.size, 0)
  assert.equal(replica.store.load().probes.length, 0)
  await replica.engine.saveConfiguration(f.draft)
  assert.equal(f.files.size, 0)
  replica.engine.setEnabled(true)
  await replica.engine.syncNow()
  const remote = await new f.SharedWebDav(f.draft).readSyncState(noop)
  assert.equal(remote.sharedHeads.length, 1)
  assert.equal(remote.manifest.datasets[0].id, data.SYNC_READER_SETTINGS_DATASET)
  assert.equal(f.trace.some(row => row.method === 'LOCK'), false)
})

test('an unrelated 409 still blocks both the connection test and sync discovery', async () => {
  const f = transportFixture()
  f.responseStatus((method, address) => method === 'GET' && address === f.legacy + 'manifest.json' ?
    response(409, '<d:error><s:exception>Conflict</s:exception></d:error>') : undefined)
  const provider = new f.SharedWebDav(f.draft, [], undefined, A)
  await assert.rejects(provider.probe(A, noop), /sync_server_http_409/)
  await assert.rejects(provider.readSyncState(noop), /sync_server_http_409/)
  assert.equal(f.trace.some(row => row.method === 'PUT'), false)
})

test('a new Nutstore root connection tests, saves and syncs in the same Koma folder', async () => {
  const root = 'https://dav.jianguoyun.com/dav'
  const f = transportFixture(root + '/Koma')
  f.directories.clear()
  f.directories.add(root + '/')
  const { replica } = engineFixture(f.SharedWebDav)
  const writer = replica(A, [['reader-settings', new Map([[pageNumber, 'true']])]])
  writer.engine.setSelection(['reader-settings'])
  const draft = { ...f.draft, directory: root }

  // Nutstore returns 409 when the top-level sync collection is absent.
  f.responseStatus((method, address) =>
    method === 'PROPFIND' && address === root + '/koma-device-sync-v5/heads/' ?
      response(409, '<d:error><s:exception>AncestorsNotFound</s:exception></d:error>') : undefined)
  await assert.rejects(new f.SharedWebDav(draft).readSyncState(noop), /sync_server_http_409/)
  f.trace.length = 0

  await writer.engine.testConnection(draft)
  assert.deepEqual(f.trace.filter(row => row.method === 'MKCOL').map(row => row.address),
    [f.draft.directory + '/', f.sharedRoot, f.sharedRoot + 'heads/'])
  assert.equal(f.files.size, 0)
  const testedRequests = f.trace.length
  await writer.engine.saveConfiguration(draft)
  assert.equal(f.trace.length, testedRequests)
  const reopened = writer.restart()
  assert.deepEqual(await reopened.connectionDraft(), f.draft)
  reopened.setEnabled(true)
  await reopened.syncNow()

  const reader = replica(B)
  reader.engine.setSelection(['reader-settings'])
  await reader.engine.saveConfiguration(f.draft)
  reader.engine.setEnabled(true)
  await reader.engine.syncNow()
  assert.equal(reader.values.get('reader-settings')?.get(pageNumber), 'true')
  assert.ok(f.trace.every(row => row.address.startsWith(f.draft.directory + '/')))
})

test('Nutstore credential edits preserve existing root and explicit subdirectory connections', async () => {
  const root = 'https://dav.jianguoyun.com/dav'
  for (const directory of [root, root + '/Existing']) {
    const f = transportFixture(directory)
    const { replica, assets } = engineFixture(f.SharedWebDav)
    const { engine, store } = replica(A)
    const credential = randomUUID()
    const original = { ...f.draft, username: 'reader@example.test', password: 'old' }
    const endpointIdentity = wire.syncDigest(JSON.stringify([original.directory, original.username]))
    assets.set(credential, original)
    store.update(state => {
      state.pendingConfiguration = { credential, endpointIdentity, selected: ['reader-settings'], automatic: false, enabled: false }
    })

    const changed = { ...original, password: 'new' }
    await engine.saveConfiguration(changed)
    assert.deepEqual(await engine.connectionDraft(), changed)
    assert.equal(engine.configuration().endpointIdentity, endpointIdentity)
    assert.equal(engine.configuration().automatic, false)
    assert.ok(f.trace.some(row => row.method === 'PUT'))
    assert.ok(f.trace.every(row => row.address.startsWith(directory + '/') &&
      !row.address.startsWith(directory + '/Koma/')))
  }
})

test('a failed head probe is reported and a later cleanup removes a probe left in heads', async () => {
  const f = transportFixture()
  const provider = new f.SharedWebDav(f.draft, [], undefined, A)
  const heads = f.sharedRoot + 'heads/'
  const headProbe = heads + 'probe-' + A + '.json'
  f.responseStatus((method, address) => method === 'PUT' && address === headProbe ? 403 : undefined)
  await assert.rejects(provider.probe(A, noop), /sync_permission_denied/)
  assert.equal(f.files.size, 0)

  f.responseStatus((method, address) => method === 'DELETE' && address === headProbe ? 403 : undefined)
  assert.equal(await provider.probe(A, noop), false)
  assert.deepEqual([...f.files.keys()], [headProbe])
  f.responseStatus(() => undefined)
  await provider.cleanProbe(A, noop, false, 5, true)
  assert.equal(f.files.size, 0)
})

test('a LAN HTTP WebDAV directory completes connection and probe cleanup', async () => {
  const f = transportFixture('http://192.168.1.4:8080/dav')
  f.directories.clear()
  const id = '11111111-1111-1111-1111-111111111111'
  await f.provider().probe(id, noop)
  assert.deepEqual(f.trace.filter(row => row.method === 'MKCOL').map(row => row.address),
    [f.draft.directory + '/', f.sharedRoot, f.sharedRoot + 'heads/'])
  assert.ok(f.trace.some(row => row.method === 'PUT' && row.address.startsWith('http://')))
  assert.equal(f.files.has(f.sharedRoot + 'probe-' + id + '.json'), false)
})

test('parallel immutable publications retain both heads and merge their selected facts', async () => {
  const f = transportFixture()
  const left = f.provider(), right = f.provider()
  const a = dataset('reader-settings', pageNumber, A, 'false')
  const b = dataset('reader-settings', animation, B, 'false')
  for (const object of a.objects.concat(b.objects)) await left.storeObject(object, noop)
  let arrived = 0, release
  const gate = new Promise(resolve => { release = resolve })
  f.onCommit(async () => { if (++arrived === 2) release(); await gate })
  const sent = [0, 0]
  assert.deepEqual(await Promise.all([
    left.publish(manifest(left.spaceId(), [a.ref]), '', noop, () => sent[0]++),
    right.publish(manifest(right.spaceId(), [b.ref]), '', noop, () => sent[1]++),
  ]), [true, true])
  assert.deepEqual(sent, [1, 1])
  const merged = await f.provider().readManifest(noop)
  assert.equal(merged.frontier.length, 2)
  const fixture = engineFixture(f.DeviceSyncWebDav)
  const reader = fixture.replica(C)
  await reader.engine.testConnection(f.draft)
  await reader.engine.confirm((await reader.engine.prepare(f.draft, ['reader-settings'])).token, [])
  assert.equal(reader.values.get('reader-settings').get(pageNumber), 'false')
  assert.equal(reader.values.get('reader-settings').get(animation), 'false')
})

test('merging one group preserves both opaque branches without reading disabled group objects', async () => {
  const f = transportFixture()
  const provider = f.provider()
  const a = dataset('reader-settings', pageNumber, A, 'false')
  const b = dataset('reader-settings', animation, B, 'false')
  for (const object of a.objects.concat(b.objects)) f.seedObject(object)
  const opaque = text => ({ id: 'future-group', schema: 9, shards: [{ bucket: '00', epoch: 1,
    hash: wire.syncDigest(text), bytes: Buffer.byteLength(text) }] })
  const oa = opaque('opaque-a'), ob = opaque('opaque-b')
  f.seedCommit(manifest(provider.spaceId(), [a.ref, oa]))
  f.seedCommit(manifest(provider.spaceId(), [b.ref, ob]))
  const reader = engineFixture(f.DeviceSyncWebDav).replica(C)
  await reader.engine.testConnection(f.draft)
  await reader.engine.confirm((await reader.engine.prepare(f.draft, ['reader-settings'])).token, [])
  const merged = await f.provider().readManifest(noop)
  assert.equal(merged.frontier.length, 1)
  assert.deepEqual(wire.syncDatasetBranches(merged.manifest, 'future-group')
    .map(ref => ref.shards[0].hash).sort(), [oa.shards[0].hash, ob.shards[0].hash].sort())
  for (const ref of [oa, ob]) assert.equal(f.trace.some(row => row.method === 'GET' &&
    row.address === f.root + wire.syncShardPath(ref.shards[0])), false)
})

test('a provider retains a newly seen head when the next listing omits it', async () => {
  const f = transportFixture(), provider = f.provider()
  const a = f.seedCommit(manifest(provider.spaceId(), []))
  const b = f.seedCommit(manifest(provider.spaceId(), [], 2))
  assert.deepEqual((await provider.readManifest(noop)).frontier, [a, b].sort())
  f.listing(names => names.filter(name => name !== b))
  assert.deepEqual((await provider.readManifest(noop)).frontier, [a, b].sort())
  assert.deepEqual((await f.provider([a, b]).readManifest(noop)).frontier, [a, b].sort(),
    'a reconstructed provider must also use the saved frontier as direct witnesses')
  f.files.delete(f.root + b)
  await assert.rejects(provider.readManifest(noop), /sync_space_changed/)
})

for (const fault of ['before-accept', 'lost-response']) {
  test('exact commit recovery after ' + fault + ' preserves the original edit dot', async () => {
    const f = transportFixture()
    const reader = engineFixture(f.DeviceSyncWebDav).replica(A,
      [['reader-settings', new Map([[pageNumber, 'true']])]])
    await reader.engine.testConnection(f.draft)
    await reader.engine.confirm((await reader.engine.prepare(f.draft, ['reader-settings'])).token, [])
    reader.values.get('reader-settings').set(pageNumber, 'false')
    f.faults.push(fault)
    await assert.rejects(reader.engine.syncNow(), /sync_remote_result_unknown/)
    const intent = clone(reader.store.load().intent)
    assert.equal(journal.syncCommitName(intent.commitBody), intent.commit)
    assert.equal(f.files.has(f.root + intent.commit), fault === 'lost-response')
    await reader.engine.syncNow()
    assert.equal(reader.store.load().intent, undefined)
    const current = await f.provider().readManifest(noop)
    const ref = wire.syncDatasetBranches(current.manifest, data.SYNC_READER_SETTINGS_DATASET)[0]
    const values = ref.shards.flatMap(shard => wire.decodeSyncShard(ref.id, shard,
      f.files.get(f.root + wire.syncShardPath(shard)), data.syncBucketKey))
    const fact = values.find(value => value.key === pageNumber)
    assert.equal(fact.values[0].value, 'false')
    assert.deepEqual(fact.values[0].version, dot(A, 2))
    assert.equal(f.trace.filter(row => row.method === 'PUT' && row.address === f.root + intent.commit).length,
      fault === 'lost-response' ? 1 : 2)
  })
}

test('a disconnected submitted intent is never retried into the old connection', async () => {
  const f = transportFixture()
  const reader = engineFixture(f.DeviceSyncWebDav).replica(A,
    [['reader-settings', new Map([[pageNumber, 'true']])]])
  await reader.engine.testConnection(f.draft)
  await reader.engine.confirm((await reader.engine.prepare(f.draft, ['reader-settings'])).token, [])
  reader.values.get('reader-settings').set(pageNumber, 'false')
  f.faults.push('before-accept')
  await assert.rejects(reader.engine.syncNow(), /sync_remote_result_unknown/)
  const name = reader.store.load().intent.commit
  await reader.engine.disconnect()
  await reader.engine.recoverOnForeground()
  assert.equal(f.files.has(f.root + name), false)
  assert.equal(reader.engine.active(), undefined)
  assert.equal(reader.store.load().intent.detached, true)
})

test('disconnect during an accepted request prevents its late callback from applying local data', async () => {
  const f = transportFixture()
  const reader = engineFixture(f.DeviceSyncWebDav).replica(A,
    [['reader-settings', new Map([[pageNumber, 'true']])]])
  await reader.engine.testConnection(f.draft)
  await reader.engine.confirm((await reader.engine.prepare(f.draft, ['reader-settings'])).token, [])
  const runtime = runtimeFixture()
  runtime.engine = reader.engine
  runtime.storage = reader.store
  runtime.refresh()
  reader.values.get('reader-settings').set(pageNumber, 'false')
  let enter, release
  const entered = new Promise(resolve => { enter = resolve })
  const resumed = new Promise(resolve => { release = resolve })
  f.onCommit(async () => { enter(); await resumed })
  const pending = runtime.sync()
  const rejected = assert.rejects(pending, /sync_connection_changed/)
  await entered
  const name = reader.store.load().intent.commit
  await runtime.disconnect()
  assert.equal(runtime.view.configured, false)
  assert.equal(runtime.view.error, '')
  release()
  await rejected
  assert.equal(runtime.view.error, '', 'the rejected old task must not publish an error into the disconnected service')
  assert.equal(runtime.view.busy, false)
  assert.equal(f.files.has(f.root + name), true, 'the in-flight request may already commit')
  assert.equal(reader.engine.active(), undefined)
  assert.equal(reader.store.load().intent.detached, true)
  const writes = f.trace.filter(row => row.method === 'PUT').length
  await reader.engine.recoverOnForeground()
  assert.equal(f.trace.filter(row => row.method === 'PUT').length, writes)
  assert.equal(reader.values.get('reader-settings').get(pageNumber), 'false')
})

test('v1 migration copies old objects and legacy probe cleanup touches only its exact v1 path', async () => {
  const f = transportFixture(), provider = f.provider()
  const a = dataset('reader-settings', pageNumber, A, 'true')
  for (const object of a.objects) f.seedObject(object, f.legacy)
  const old = { ...manifest(A, [a.ref]), schema: 1, minWriter: 1 }
  f.files.set(f.legacy + 'manifest.json', JSON.stringify(old))
  const before = await provider.readManifest(noop)
  assert.ok(before.legacyHash)
  const next = { ...before.manifest, revision: 2 }
  assert.equal(await provider.publish(next, before.etag, noop), true)
  for (const object of a.objects) assert.equal(f.files.get(f.root + wire.syncShardPath(object.ref)), object.body)
  for (const name of [...f.files.keys()]) if (name.startsWith(f.legacy)) f.files.delete(name)
  const current = await f.provider().readManifest(noop)
  assert.equal(await f.provider().readObject(current.manifest.datasets[0].shards[0], noop), a.objects[0].body)
  const id = '11111111-1111-1111-1111-111111111111'
  f.files.set(f.legacy + 'probe-' + id + '.json', 'old-probe')
  f.files.set(f.root + 'probe-' + id + '.json', 'new-probe')
  await provider.cleanProbe(id, noop, true)
  assert.equal(f.files.has(f.legacy + 'probe-' + id + '.json'), false)
  assert.equal(f.files.get(f.root + 'probe-' + id + '.json'), 'new-probe')
})

test('combining individually valid opaque snapshots never publishes an invalid aggregate commit', async () => {
  const f = transportFixture(), provider = f.provider()
  const a = dataset('reader-settings', pageNumber, A, 'false')
  const b = dataset('reader-settings', animation, B, 'false')
  for (const object of a.objects.concat(b.objects)) f.seedObject(object)
  for (const [prefix, selected] of [['left', a], ['right', b]]) {
    const refs = Array.from({ length: 127 }, (_, index) => ({ id: prefix + '-' + index,
      schema: 9, shards: [] }))
    const head = manifest(provider.spaceId(), [selected.ref].concat(refs))
    const name = f.seedCommit(head)
    assert.doesNotThrow(() => journal.decodeSyncCommit(name, f.files.get(f.root + name)))
  }
  const reader = engineFixture(f.DeviceSyncWebDav).replica(C)
  await reader.engine.testConnection(f.draft)
  const preview = await reader.engine.prepare(f.draft, ['reader-settings'])
  await assert.rejects(reader.engine.confirm(preview.token, []), /sync_(invalid_datasets|round_too_large|manifest_too_large)/)
  assert.equal(f.trace.some(row => row.method === 'PUT' && journal.SYNC_COMMIT_NAME.test(row.address.slice(f.root.length))),
    false, 'invalid aggregate metadata must be rejected before its immutable name becomes discoverable')
})

test('migration preserves protected v1 maintenance objects without advancing or finishing old maintenance', async () => {
  const f = transportFixture(), provider = f.provider()
  const current = dataset('reader-settings', pageNumber, A, 'false')
  const previous = dataset('reader-settings', pageNumber, A, 'true')
  for (const object of current.objects.concat(previous.objects)) f.seedObject(object, f.legacy)
  const old = { ...manifest(A, [current.ref], 2), schema: 1, minWriter: 1, epoch: 2,
    maintenance: true, previous: [previous.ref] }
  const original = JSON.stringify(old)
  f.files.set(f.legacy + 'manifest.json', original)
  const remote = await provider.readManifest(noop)
  assert.equal(remote.manifest.maintenance, false)
  assert.equal(await provider.publish({ ...remote.manifest, revision: 3 }, remote.etag, noop), true)
  assert.equal(f.files.get(f.legacy + 'manifest.json'), original)
  assert.equal(f.trace.some(row => row.address.startsWith(f.legacy) &&
    (row.method === 'PUT' || row.method === 'DELETE' || row.method === 'MKCOL')), false)
  for (const object of current.objects.concat(previous.objects)) {
    assert.equal(f.files.get(f.root + wire.syncShardPath(object.ref)), object.body)
  }
})

test('retrying a missing commit preserves opaque references without downloading disabled group data', async () => {
  const f = transportFixture(), provider = f.provider()
  const selected = dataset('reader-settings', pageNumber, A, 'true')
  for (const object of selected.objects) f.seedObject(object)
  const body = 'opaque-disabled-group'
  const opaque = { id: 'future-group', schema: 9, shards: [{ bucket: '00', epoch: 1,
    hash: wire.syncDigest(body), bytes: Buffer.byteLength(body) }] }
  const opaqueAddress = f.root + wire.syncShardPath(opaque.shards[0])
  f.files.set(opaqueAddress, body)
  f.seedCommit(manifest(provider.spaceId(), [selected.ref, opaque]))
  const reader = engineFixture(f.DeviceSyncWebDav).replica(B)
  await reader.engine.testConnection(f.draft)
  await reader.engine.confirm((await reader.engine.prepare(f.draft, ['reader-settings'])).token, [])
  reader.values.get('reader-settings').set(pageNumber, 'false')
  f.faults.push('before-accept')
  await assert.rejects(reader.engine.syncNow(), /sync_remote_result_unknown/)
  await reader.engine.syncNow()
  assert.equal(f.trace.some(row => row.method === 'GET' && row.address === opaqueAddress), false,
    'recovery must retain the ordinary unselected-group transfer boundary')
})

test('a first automatic connection retries local application without losing the received fact', async () => {
  const f = transportFixture(), provider = f.provider()
  const remote = dataset('reader-settings', pageNumber, A, 'true')
  for (const object of remote.objects) f.seedObject(object)
  f.seedCommit(manifest(provider.spaceId(), [remote.ref]))
  const reader = engineFixture(f.DeviceSyncWebDav).replica(B)
  reader.engine.setSelection(['reader-settings'])
  await reader.engine.saveConfiguration(f.draft)
  reader.engine.setEnabled(true)
  const owner = reader.engine.owner
  const commit = owner.commit.bind(owner)
  let fail = true
  owner.commit = async (...args) => {
    if (fail) { fail = false; throw new Error('synthetic_owner_boundary') }
    return commit(...args)
  }
  await assert.rejects(reader.engine.syncNow(), /synthetic_owner_boundary/)
  assert.equal(reader.engine.active(), undefined)
  await reader.engine.syncNow()
  assert.ok(reader.engine.active(), 'automatic retry must finish the previously interrupted receive')
  assert.equal(reader.values.get('reader-settings').get(pageNumber), 'true')
})

test('service pause preserves scope and capture dots, blocks sync traffic, and is local to one engine', async () => {
  const f = transportFixture()
  const fixture = engineFixture(f.DeviceSyncWebDav)
  const source = 'org.mangadex.koma'
  const work = 'mdx:11111111-1111-1111-1111-111111111111'
  const chapter = 'ch:22222222-2222-2222-2222-222222222222'
  const positionKey = data.syncKey(['position', source, work, chapter])
  const value = JSON.stringify({ page: 1, total: 8, pageTable: 'a'.repeat(64) })
  const left = fixture.replica(A, [['reader-settings', new Map([[pageNumber, 'true']])],
    ['reading', new Map([[positionKey, value]])]])
  const right = fixture.replica(B)
  for (const replica of [left, right]) {
    await replica.engine.testConnection(f.draft)
    await replica.engine.confirm((await replica.engine.prepare(f.draft, ['reading', 'reader-settings'])).token, [])
  }
  left.store.update(state => { delete state.active.enabled })
  assert.equal(left.engine.isEnabled(), true, 'legacy credentials default to enabled')
  left.engine.setAutomatic(true)
  const before = clone(left.engine.active())
  const scope = left.engine.readingScope()
  const stale = await left.engine.prepare(f.draft, ['reading', 'reader-settings'])
  left.engine.setEnabled(false)
  assert.equal(left.engine.isEnabled(), false)
  assert.equal(left.engine.active().credential, before.credential)
  assert.deepEqual(left.engine.selection(), before.selected)
  assert.equal(left.engine.active().automatic, true)
  assert.equal(left.engine.readingScope(), scope)
  const requests = f.trace.length
  await assert.rejects(left.engine.syncNow(), /disabled|paused/)
  await assert.rejects(left.engine.prepare(f.draft, ['reading']), /disabled|paused/)
  await assert.rejects(left.engine.confirm(stale.token, []), /disabled|paused|preview_changed|connection_changed/)
  await left.engine.recoverOnForeground()
  assert.equal(f.trace.length, requests)
  left.values.get('reading').delete(positionKey)
  const captured = left.engine.recordEdits('reading', [{ key: positionKey, kind: 'delete', value: '' }])
  assert.ok(captured)
  assert.equal(f.trace.length, requests)
  right.values.get('reader-settings').set(pageNumber, 'false')
  await right.engine.syncNow()
  assert.equal(right.engine.isEnabled(), true)
  assert.equal(left.values.get('reader-settings').get(pageNumber), 'true')
  left.engine.setEnabled(true)
  await left.engine.syncNow()
  assert.equal(left.values.get('reader-settings').get(pageNumber), 'false')
  const remote = await f.provider().readManifest(noop)
  const refs = wire.syncDatasetBranches(remote.manifest, data.SYNC_READING_DATASET)
  const stored = refs.flatMap(ref => ref.shards.flatMap(shard => wire.decodeSyncShard(ref.id, shard,
    f.files.get(f.root + wire.syncShardPath(shard)), data.syncBucketKey))).find(fact => fact.key === positionKey)
  assert.deepEqual(stored.barriers.find(edit => edit.kind === 'delete').version, captured)
  const reread = JSON.stringify({ page: 0, total: 8, date: 500 })
  left.values.get('reading').set(positionKey, reread)
  const staged = left.engine.recordEdits('reading', [{ key: positionKey, kind: 'set', value: reread }])
  assert.ok(staged)
  let enter, release
  const entered = new Promise(resolve => { enter = resolve })
  const gate = new Promise(resolve => { release = resolve })
  const snapshot = left.engine.owner.snapshot.bind(left.engine.owner)
  left.engine.owner.snapshot = async (...args) => { enter(); await gate; return snapshot(...args) }
  const cancelled = assert.rejects(left.engine.syncNow(), /connection_changed|disabled|paused/)
  await entered
  left.engine.setEnabled(false)
  release()
  await cancelled
  assert.equal(left.engine.readingWritePending(staged), true)
  left.engine.setEnabled(true)
  await left.engine.syncNow()
  await right.engine.syncNow()
  assert.equal(right.values.get('reading').get(positionKey), reread)
})

test('pause invalidates an in-flight callback but keeps its intent for enabled recovery', async () => {
  const f = transportFixture()
  const reader = engineFixture(f.DeviceSyncWebDav).replica(A,
    [['reader-settings', new Map([[pageNumber, 'true']])]])
  await reader.engine.testConnection(f.draft)
  await reader.engine.confirm((await reader.engine.prepare(f.draft, ['reader-settings'])).token, [])
  reader.values.get('reader-settings').set(pageNumber, 'false')
  let enter, release
  const entered = new Promise(resolve => { enter = resolve })
  const resumed = new Promise(resolve => { release = resolve })
  f.onCommit(async () => { enter(); await resumed })
  const pending = reader.engine.syncNow()
  const rejected = assert.rejects(pending, /connection_changed|disabled|paused/)
  await entered
  reader.engine.setEnabled(false)
  const name = reader.store.load().intent.commit
  release()
  await rejected
  assert.equal(reader.engine.isEnabled(), false)
  assert.ok(reader.store.load().intent)
  assert.notEqual(reader.store.load().intent.detached, true)
  const requests = f.trace.length
  await reader.engine.recoverOnForeground()
  assert.equal(f.trace.length, requests)
  assert.equal(await reader.engine.testConnection(f.draft, ['reader-settings']), false)
  assert.ok(reader.store.load().intent, 'a synthetic probe must not consume the paused receipt')
  assert.equal(reader.engine.isEnabled(), false)
  f.onCommit(async () => {})
  reader.engine.setAutomatic(true)
  reader.engine.setEnabled(true)
  await reader.engine.recoverOnForeground()
  assert.equal(reader.engine.isEnabled(), true, 'the old intent must preserve the latest service switch')
  assert.equal(reader.engine.active().automatic, true, 'receipt recovery must keep the latest automatic preference')
  assert.equal(reader.store.load().intent, undefined)
  assert.equal(f.files.has(f.root + name), true)
  assert.equal(f.trace.filter(row => row.method === 'PUT' && row.address === f.root + name).length, 1)
})

test('paused runtime keeps Reader clears and bookmarks local until enabled', async () => {
  const f = transportFixture()
  const source = 'org.example.login', work = 'account-work:42'
  const comicId = source + ':' + work
  const recentKey = data.syncKey(['recent', source, work])
  const chapter = 'chapter:42:2'
  const recent = JSON.stringify(data.syncReadingRecent(source, chapter, 123, 'Work', source, 'Chapter', 4))
  const reader = engineFixture(f.DeviceSyncWebDav).replica(A, [['reading', new Map([[recentKey, recent]])]])
  await reader.engine.testConnection(f.draft)
  await reader.engine.confirm((await reader.engine.prepare(f.draft, ['reading'])).token, [])
  const signals = compile('DeviceSyncSignals')
  const runtime = runtimeFixture({ './DeviceSyncSignals': signals,
    '@kit.ArkTS': { util: { generateRandomUUID: require('node:crypto').randomUUID } } })
  runtime.engine = reader.engine
  runtime.storage = reader.store
  runtime.owners = {
    receivedSubscriptions: () => [], readingAcknowledged: () => false,
    sourceIdentity: id => id === comicId ? { source, work } : undefined,
    readingActionAcknowledged: capture => !!runtime.owners.readingActionReceipt(capture),
    readingActionReceipt: capture => reader.store.load().readingReceipts?.find(row => row.key === signals.deviceSyncActionCaptureKey(capture)),
  }
  runtime.refresh()
  let fired = false
  runtime.timer = setTimeout(() => { fired = true }, 30)
  runtime.timer.unref()
  runtime.setEnabled(false)
  const scope = reader.engine.readingScope()
  const captures = runtime.stageReaderActions([
    { comicId, chapterId: '', kind: 'clear-history' },
    { comicId, chapterId: chapter, kind: 'bookmark' },
  ])
  assert.equal(captures.length, 2)
  const requests = f.trace.length
  await runtime.recordReaderActions(captures, scope)
  assert.equal(reader.engine.knownReadingValue(recentKey), undefined)
  assert.equal(reader.engine.active().groups[0].pending.length, 2)
  assert.equal(f.trace.length, requests)
  await new Promise(resolve => setTimeout(resolve, 50))
  assert.equal(fired, false)
  runtime.setEnabled(true)
  await reader.engine.syncNow()
  assert.equal(reader.engine.active().groups[0].pending.length, 0)
})

test('disconnect removes this engine probe credentials while pause and another engine keep theirs', async () => {
  const fixture = engineFixture()
  const left = fixture.replica(A), right = fixture.replica(B)
  for (const replica of [left, right]) {
    await replica.engine.testConnection(fixture.draft)
    await replica.engine.confirm((await replica.engine.prepare(fixture.draft, ['reader-settings'])).token, [])
  }
  const leftCredential = left.engine.active().credential
  const rightCredential = right.engine.active().credential
  const leftProbe = '11111111-1111-1111-1111-111111111111'
  const rightProbe = '22222222-2222-2222-2222-222222222222'
  fixture.assets.set(leftProbe, clone(fixture.draft))
  fixture.assets.set(rightProbe, clone(fixture.draft))
  left.store.update(state => { state.probes.push({ credential: leftProbe, id: C, collection: 2 }) })
  right.store.update(state => { state.probes.push({ credential: rightProbe, id: C, collection: 2 }) })
  const before = clone(left.store.load())
  left.engine.setEnabled(false)
  assert.equal(fixture.assets.has(leftCredential), true)
  assert.equal(fixture.assets.has(leftProbe), true)
  await left.engine.disconnect()
  assert.deepEqual(left.store.load().probes, [])
  assert.equal(fixture.assets.has(leftCredential), false)
  assert.equal(fixture.assets.has(leftProbe), false)
  assert.equal(left.store.load().replica, before.replica)
  assert.equal(left.store.load().counter, before.counter)
  assert.equal(fixture.assets.has(rightCredential), true)
  assert.equal(fixture.assets.has(rightProbe), true)
  assert.equal(right.store.load().probes.length, 1)
  assert.equal(right.engine.isEnabled(), true)
})

test('reading backup and sync project the saved chapter and page without consuming local organization', async () => {
  const { owner, reader, files, filesDir, backupExportReader } = await readingDevice(engineFixture(), A, new Map())
  const source = 'com.example.reader', work = 'book', comicId = source + ':' + work
  reader.saveSourceHistory({ comicId, sourceId: source, mangaId: work, title: 'Book', sourceName: 'Reader',
    chapterId: '66', chapterTitle: 'Chapter 66' })
  reader.saveProgress({ comicId, chapterId: '66', pageIndex: 4, totalPages: 16,
    progressRatio: 0.25, completed: false, updatedAt: 100 })
  assert.equal(reader.flush(), true)
  const snapshot = () => owner.snapshot('reading', false, undefined, undefined, false)
  const original = await snapshot()
  const originalBackup = backupExportReader()
  assert.ok(original.values.some(row => row.key === data.syncKey(['position', source, work, '66'])))
  assert.equal(originalBackup.progress.find(row => row.comicId === comicId).pageIndex, 4)

  const organizationPath = filesDir + '/reader-chapter-orders.v1.json'
  const organization = JSON.stringify({ version: 3, orders: [{ sourceId: source, workId: comicId,
    orderedIds: ['68', '66'], overrides: { 66: { category: 'notice' }, 68: { edition: 'tankobon' } } }] })
  files.set(organizationPath, organization)
  const originalGet = files.get
  const originalHas = files.has
  files.get = function (file) {
    assert.notEqual(file, organizationPath, 'backup and sync never read the organization record')
    return originalGet.call(this, file)
  }
  files.has = function (file) {
    assert.notEqual(file, organizationPath, 'backup and sync never resolve the organization record')
    return originalHas.call(this, file)
  }
  try {
    assert.deepEqual(backupExportReader(), originalBackup)
    assert.deepEqual(await snapshot(), original)
  } finally {
    delete files.get
    delete files.has
  }
  assert.equal(files.get(organizationPath), organization)
})
