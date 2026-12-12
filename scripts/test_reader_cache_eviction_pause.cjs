const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const vm = require('node:vm')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

function loadCache(directory, options = {}) {
  const io = {
    accessSync: options.accessSync || fs.existsSync,
    mkdirSync: (dir, recursive) => fs.mkdirSync(dir, { recursive }),
    OpenMode: { READ_ONLY: 0, WRITE_ONLY: 1, CREATE: 2, TRUNC: 4 },
    openSync: (file, mode) => ({ fd: fs.openSync(file, mode ? 'w' : 'r') }),
    writeSync: (fd, bytes) => fs.writeSync(fd, typeof bytes === 'string' ? bytes : new Uint8Array(bytes)),
    fsyncSync: fd => fs.fsyncSync(fd),
    closeSync: file => fs.closeSync(file.fd),
    statSync: fs.statSync,
    renameSync: fs.renameSync,
    unlinkSync: fs.unlinkSync,
    readTextSync: file => fs.readFileSync(file, 'utf8'),
    listFileSync: options.listFileSync || fs.readdirSync,
    listFile: options.listFile || fs.promises.readdir,
    unlink: fs.promises.unlink,
    access: async file => fs.existsSync(file),
    stat: async source => typeof source === 'number' ? fs.fstatSync(source) : fs.promises.stat(source),
    open: async (file, mode) => ({ fd: fs.openSync(file, mode ? 'w' : 'r') }),
    write: async (fd, bytes) => fs.writeSync(fd, typeof bytes === 'string' ? bytes : new Uint8Array(bytes)),
    read: async (fd, bytes) => fs.readSync(fd, new Uint8Array(bytes)),
    close: async file => fs.closeSync(file.fd),
    rename: options.rename || fs.promises.rename,
  }
  class Task {
    constructor(work, ...args) { this.run = () => work(...args) }
    setCloneList() {}
  }
  // Reproduce a runtime that refuses the custom shared row used by 1.7.7.
  class SharedManifestMap extends Map {
    set(key, value) {
      if (typeof key !== 'string' || typeof value !== 'string') {
        throw Object.assign(new TypeError('Only accept sendable value'), { code: 401 })
      }
      return super.set(key, value)
    }
  }
  const exports = {}
  const imports = {
    '@kit.CoreFileKit': { fileIo: io },
    '@kit.PerformanceAnalysisKit': { hiTraceMeter: { startTrace() {}, finishTrace() {} } },
    '@kit.ArkTS': { buffer: Buffer, collections: { Map: SharedManifestMap }, taskpool: { Task,
      execute: async (work, ...args) => {
        if (options.workerGate) await options.workerGate
        return typeof work === 'function' ? work(...args) : work.run()
      } } },
  }
  const imageFileContent = {}
  vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/model/ImageFileContent.ets'), 'utf8').replace(/^@Concurrents*$/gm, ''), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText, { exports: imageFileContent, require: name => imports[name] })
  vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/model/RemoteImageCacheStore.ets'), 'utf8')
    .replace(/^@(?:Concurrent|Sendable)$/gm, ''), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText, {
    exports, require: name => name === './ImageFileContent' ? imageFileContent : imports[name],
    console: { info() {}, error: options.onError || (() => {}) }, JSON: options.json || JSON, setTimeout, clearTimeout,
  })
  return new exports.RemoteImageCacheStore(directory, options.directoryName, options.coalesceAccessWrites,
    options.restoreInBackground)
}

test('failed manifest access cannot publish an empty cache and retries in queue order', async () => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-index-retry-'))
  try {
    const root = path.join(directory, 'probe')
    fs.mkdirSync(root)
    const file = path.join(root, '1.jpg')
    const manifest = path.join(root, 'manifest.v1.json')
    fs.writeFileSync(file, 'test')
    fs.writeFileSync(manifest, JSON.stringify({ schemaVersion: 1, entries: [
      { key: '1', url: 'https://cache.invalid/1.jpg', path: file, size: 4, lastAccessAt: 1 }
    ] }))
    let denied = true
    const cache = loadCache(directory, {
      directoryName: 'probe', restoreInBackground: true,
      accessSync(file) {
        if (file === manifest && denied) throw new Error('unavailable')
        return fs.existsSync(file)
      }
    })
    await assert.rejects(cache.waitForManifest(), /unavailable/)
    await assert.rejects(cache.stats(), /unavailable/)
    denied = false
    const [first, next] = await Promise.all([cache.stats(), cache.stats()])
    assert.equal(first.totalBytes, 4)
    assert.equal(next.entryCount, 1)
    await cache.waitForManifest()
  } finally {
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('startup can apply the saved quota after the reader manifest is ready', { timeout: 3000 }, async () => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-reader-restore-quota-'))
  try {
    const root = path.join(directory, 'reader-remote-image-cache')
    fs.mkdirSync(root)
    const older = path.join(root, 'older.jpg')
    const newer = path.join(root, 'newer.jpg')
    fs.writeFileSync(older, Buffer.alloc(4))
    fs.writeFileSync(newer, Buffer.alloc(4))
    fs.writeFileSync(path.join(root, 'manifest.v1.json'), JSON.stringify({ schemaVersion: 1, entries: [
      { key: 'older', url: 'https://cache.invalid/a.jpg', path: older, size: 4, lastAccessAt: 1 },
      { key: 'newer', url: 'https://cache.invalid/b.jpg', path: newer, size: 4, lastAccessAt: 2 },
    ] }))
    let releaseWorker
    const workerGate = new Promise(resolve => { releaseWorker = resolve })
    const cache = loadCache(directory, { restoreInBackground: true, workerGate })
    const applyPolicy = cache.waitForManifest().then(() => cache.maintainIfOver(4))
    assert.equal(fs.existsSync(older), true)
    releaseWorker()
    await applyPolicy
    await cache.stats()
    assert.equal(fs.existsSync(older), false)
    assert.equal(fs.existsSync(newer), true)
  } finally {
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('a lookup and clear issued during cover index restore run in order', { timeout: 3000 }, async () => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-cover-restore-'))
  try {
    const url = 'https://cache.invalid/restored.jpg'
    let finishCheckpoint
    const checkpoint = new Promise(resolve => { finishCheckpoint = resolve })
    const initial = loadCache(directory, {
      async rename(source, destination) {
        await fs.promises.rename(source, destination)
        if (destination.endsWith('/manifest.v1.json')) finishCheckpoint()
      },
    })
    const file = await initial.put(url, undefined, new ArrayBuffer(8))
    await checkpoint
    let releaseWorker
    const workerGate = new Promise(resolve => { releaseWorker = resolve })
    const restored = loadCache(directory, { restoreInBackground: true, workerGate })
    const lookup = restored.get(url)
    const clear = restored.clear()
    releaseWorker()
    assert.equal(await lookup, file)
    await clear
    assert.equal((await restored.stats()).entryCount, 0)
    assert.equal(fs.existsSync(file), false)
  } finally {
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('several cover cache hits return before one shared checkpoint', { timeout: 3000 }, async () => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-cover-checkpoint-'))
  try {
    const directoryName = 'cover-cache'
    let resolveCheckpoint
    const checkpoint = new Promise(resolve => { resolveCheckpoint = resolve })
    let writes = 0
    const cache = loadCache(directory, {
      directoryName,
      coalesceAccessWrites: true,
      async rename(source, destination) {
        await fs.promises.rename(source, destination)
        if (destination.endsWith('/manifest.v1.json')) {
          writes += 1
          resolveCheckpoint(destination)
        }
      },
    })
    const urls = ['https://cache.invalid/a.jpg', 'https://cache.invalid/b.jpg']
    const expectedFiles = await Promise.all(urls.map(url => cache.put(url, undefined, new ArrayBuffer(8))))
    const results = await Promise.all([...urls, ...urls].map(url => cache.get(url, undefined)))
    assert.deepEqual(results, [...expectedFiles, ...expectedFiles])
    assert.equal(writes, 0)
    const manifest = JSON.parse(fs.readFileSync(await checkpoint, 'utf8'))
    assert.equal(writes, 1)
    assert.deepEqual(manifest.entries.map(entry => entry.path).sort(), expectedFiles.sort())
  } finally {
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('a large image index remains readable when the whole manifest cannot be serialized at once', async () => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-reader-large-manifest-'))
  try {
    const root = path.join(directory, 'reader-remote-image-cache')
    fs.mkdirSync(root)
    const entries = Array.from({ length: 360 }, (_, i) => ({
      key: 'fixture-' + i, url: 'https://cache.invalid/' + '漫画🧭'.repeat(80) + '/' + i,
      path: path.join(root, 'fixture-' + i + '.jpg'), size: 42, lastAccessAt: i,
    }))
    const original = { schemaVersion: 1, entries }
    const manifest = path.join(root, 'manifest.v1.json')
    fs.writeFileSync(manifest, JSON.stringify(original))
    for (const entry of entries) fs.writeFileSync(entry.path, Buffer.alloc(entry.size))
    const cache = loadCache(directory, { json: {
      parse: JSON.parse,
      stringify(value) {
        const result = JSON.stringify(value)
        if (result?.length > 64 * 1024) throw new Error('fixture shared heap allocation failed')
        return result
      },
    } })
    assert.equal(await cache.invalidatePath(entries[0].path), true)
    assert.deepEqual(JSON.parse(fs.readFileSync(manifest, 'utf8')), { schemaVersion: 1, entries: entries.slice(1) })
    assert.equal((await loadCache(directory).stats()).entryCount, entries.length - 1)
    // A partial directory listing and a real eviction can happen together.
    fs.unlinkSync(entries[1].path)
    const partial = loadCache(directory, {
      listFileSync: dir => fs.readdirSync(dir).filter(name => name !== path.basename(entries[2].path)),
    })
    assert.equal((await partial.stats()).entryCount, entries.length - 2)
    assert.deepEqual(JSON.parse(fs.readFileSync(manifest, 'utf8')).entries, entries.slice(2))
  } finally {
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('background eviction reports a directory failure and a later request can retry', async () => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-reader-eviction-failure-'))
  let attempts = 0
  const errors = []
  const cache = loadCache(directory, {
    listFile: async (...args) => {
      attempts += 1
      if (attempts === 1) throw Error('directory temporarily unavailable')
      return fs.promises.readdir(...args)
    },
    onError: (...args) => errors.push(args),
  })
  try {
    await cache.put('https://cache.invalid/failure.jpg', undefined, new Uint8Array(4).buffer)
    cache.maintainIfOver(1)
    await new Promise(resolve => setTimeout(resolve, 30))
    assert.equal(errors.length, 1)
    assert.equal((await cache.stats()).entryCount, 1)
    cache.maintainIfOver(1)
    await cache.stats()
    assert.equal(attempts, 2)
    assert.equal((await cache.stats()).entryCount, 0)
  } finally {
    await cache.clear()
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('archive extraction coalesces requests, publishes exact bytes and preserves the old file on retry failure', async () => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-reader-archive-cache-'))
  const cache = loadCache(directory)
  const bytes = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3])
  const seed = 'archive:book:page'
  let writes = 0
  const extract = async destination => {
    writes += 1
    await fs.promises.writeFile(destination, bytes)
  }
  try {
    const [page, samePage] = await Promise.all([
      cache.getOrExtractFile('001.jpg', seed, extract, false),
      cache.getOrExtractFile('001.jpg', seed, extract, false),
    ])
    assert.equal(page, samePage)
    assert.equal(writes, 1)
    assert.deepEqual(fs.readFileSync(page), bytes)
    assert.equal(cache.avifAtPath(page), false)
    await assert.rejects(cache.getOrExtractFile('001.jpg', seed, async destination => {
      await fs.promises.writeFile(destination, Buffer.from([8]))
      throw Error('archive checksum failed')
    }, true), /archive checksum failed/)
    assert.equal(fs.existsSync(page + '.extract.tmp'), false)
    assert.equal(await cache.getOrExtractFile('001.jpg', seed, extract, false), page)
    assert.equal(writes, 1)
    assert.deepEqual(fs.readFileSync(page), bytes)
  } finally {
    await cache.clear()
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('continuous reader cache eviction waits for interaction and keeps the newest quota', async () => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-reader-eviction-pause-'))
  let unlisted
  const cache = loadCache(directory, {
    listFile: async root => (await fs.promises.readdir(root)).filter(name => name !== unlisted),
  })
  const bytes = new Uint8Array(4).buffer
  const first = await cache.put('https://cache.invalid/a.jpg', undefined, bytes)
  await cache.put('https://cache.invalid/b.jpg', undefined, bytes)
  const current = await cache.put('https://cache.invalid/c.jpg', undefined, bytes)
  unlisted = path.basename(current)
  cache.setEvictionPaused(true)
  cache.maintainIfOver(8, current)
  cache.maintainIfOver(4, current)
  assert.equal(fs.existsSync(first), true, 'interaction must not run directory cleanup')
  cache.setEvictionPaused(false)
  await cache.stats()
  assert.equal(fs.existsSync(first), false, 'the latest quota runs after interaction settles')
  assert.equal(fs.existsSync(current), true, 'the displayed page stays protected')
  assert.equal(await cache.get('https://cache.invalid/c.jpg'), current, 'a partial listing cannot orphan a visible page')
  await cache.clear()
  fs.rmSync(directory, { recursive: true, force: true })
})

test('reader page lookup keeps the body usable after cached metadata is evicted', async () => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-reader-cache-page-'))
  const cache = loadCache(directory)
  try {
    const image = await cache.put('https://cache.invalid/page.jpg', undefined, new Uint8Array(4).buffer, 'page')
    const descriptor = '{"hint":{"kind":"短图","mode":"remove"},"requiredImageDecode":null}'
    const metadata = await cache.put('source-image-processing.json', undefined, new TextEncoder().encode(descriptor).buffer, 'metadata')
    const cachedPage = await cache.getReaderPage('page', 'metadata')
    assert.equal(cachedPage.imagePath, image)
    assert.equal(cachedPage.metadataPath, metadata)
    assert.equal(cachedPage.metadataText, descriptor)

    fs.unlinkSync(metadata)
    const imageOnly = await cache.getReaderPage('page', 'metadata')
    assert.equal(imageOnly.imagePath, image)
    assert.equal(imageOnly.metadataPath, undefined)
    assert.equal(imageOnly.metadataText, undefined)
    assert.equal((await cache.stats()).entryCount, 1)

    fs.unlinkSync(image)
    const unavailable = await cache.getReaderPage('page', 'metadata')
    assert.equal(unavailable.imagePath, undefined)
    assert.equal(unavailable.metadataPath, undefined)
    assert.equal((await cache.stats()).entryCount, 0)
  } finally {
    await cache.clear()
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('a seeded reader request finds and replaces the original cache file across mirrors', async () => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-reader-cache-seed-'))
  const cache = loadCache(directory)
  const seed = ' source:第十话/页1🙂 '
  const original = new Uint8Array([1, 2, 3])
  const replacement = new Uint8Array([8, 9])
  try {
    const file = await cache.put('https://cache.invalid/a.jpg', undefined, original.buffer, seed)
    assert.equal(path.basename(file), '36b978a5e1b2af4a.jpg')
    const mirror = 'https://mirror.invalid/a.jpg'
    const cached = await cache.getOrFetch(mirror, { Referer: mirror }, async () => {
      throw Error('the published image should be a cache hit')
    }, seed.trim())
    assert.equal(cached, file)
    const refreshed = await cache.getOrFetch(mirror, undefined, async () => replacement.buffer, seed, true)
    assert.equal(refreshed, file)
    assert.deepEqual(fs.readFileSync(file), Buffer.from(replacement))
    assert.equal((await cache.getReaderPage(seed)).imagePath, file)
  } finally {
    await cache.clear()
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('an unseeded reader request reuses the original header-scoped cache entry', async () => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-reader-cache-headers-'))
  const cache = loadCache(directory)
  const url = 'https://cache.invalid/page.jpg'
  const headers = { Referer: 'https://a.invalid/' }
  const otherHeaders = { Referer: 'https://b.invalid/' }
  try {
    const old = await cache.put(url, headers, new Uint8Array([1, 2]).buffer)
    assert.equal(await cache.getOrFetch(url, headers, async () => {
      throw Error('the original header scope should still hit')
    }), old)
    const fresh = await cache.getOrFetch(url, otherHeaders, async () => new Uint8Array([8, 9]).buffer)
    assert.notEqual(fresh, old)
    assert.deepEqual(fs.readFileSync(old), Buffer.from([1, 2]))
    assert.deepEqual(fs.readFileSync(fresh), Buffer.from([8, 9]))
    assert.equal(await cache.get(url, otherHeaders), fresh)
  } finally {
    await cache.clear()
    fs.rmSync(directory, { recursive: true, force: true })
  }
})
