const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const crypto = require('node:crypto')
const { gzipSync, gunzipSync, createGzip, createGunzip } = require('node:zlib')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH || '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
function evaluate(model, requireMock, json = JSON) {
 const src = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/model', model + '.ets'), 'utf8')
 const js = ts.transpileModule(src, { compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS } }).outputText
 const exports = {}
 new Function('exports', 'require', 'JSON', js)(exports, name =>
   name === '../i18n/AppDateTime' ? evaluate('../i18n/AppDateTime', key => key === '@kit.LocalizationKit' ?
    { i18n: { System: { is24HourClock: () => true } } } : { AppStrings: { effectiveLocale: () => 'zh-Hans' } }) :
   name === '../Sha256' ? evaluate('../Sha256', requireMock, json) : requireMock(name), json)
 return exports
}
const exactBytes = b => b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength)
const seekPositions = new Map()
const fileIoBytes = {
 WhenceType: { SEEK_SET: 0 },
 lseek: (fd, offset) => seekPositions.set(fd, offset),
 OpenMode: { READ_ONLY: fs.constants.O_RDONLY, WRITE_ONLY: fs.constants.O_WRONLY, READ_WRITE: fs.constants.O_RDWR,
  CREATE: fs.constants.O_CREAT, TRUNC: fs.constants.O_TRUNC },
 open: async (p, mode) => ({ fd: fs.openSync(p, mode) }),
 stat: async fd => fs.fstatSync(fd),
 read: async (fd, bytes) => {
  if (!seekPositions.has(fd)) return fs.readSync(fd, Buffer.from(bytes))
  const position = seekPositions.get(fd)
  const count = fs.readSync(fd, Buffer.from(bytes), 0, bytes.byteLength, position)
  seekPositions.set(fd, position + count)
  return count
 },
 write: async (fd, bytes) => fs.writeSync(fd, Buffer.from(bytes)),
 fsync: async fd => fs.fsyncSync(fd), close: async file => { seekPositions.delete(file.fd); fs.closeSync(file.fd) },
 rename: fs.promises.rename, unlink: fs.promises.unlink, mkdtemp: fs.promises.mkdtemp,
 mkdir: (p, recursive) => fs.promises.mkdir(p, { recursive }),
 access: async p => fs.existsSync(p),
 readText: p => fs.promises.readFile(p, 'utf8'), rmdir: p => fs.promises.rm(p, { recursive: true }),
}
const arkTS = { buffer: { from(value, ...args) {
 const bytes = Buffer.from(value, ...args)
 return typeof value === 'string' ? Buffer.from(exactBytes(bytes)) : bytes
} }, util: { TextDecoder: { create(label, options) {
 const decoder = new TextDecoder(label, options)
 return { decodeToString: (bytes, settings) => decoder.decode(bytes, settings) }
} }, TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value) } },
 generateRandomUUID: () => crypto.randomUUID(), Type: { BASIC_URL_SAFE: 2 }, Base64Helper: class {
 encodeSync(bytes, type) {
  assert.ok(bytes.length <= 64 * 1024, 'large ciphertext must be encoded in bounded chunks')
  return Uint8Array.from(Buffer.from(Buffer.from(bytes).toString(type === 2 ? 'base64url' : 'base64')))
 }
 encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64') }
 decodeSync(value) { return Uint8Array.from(Buffer.from(value, 'base64')) }
} } }
const backupDoc = evaluate('BackupDocumentJson', () => {})
const zlibKit = { zlib: {
 CompressLevel: { COMPRESS_LEVEL_DEFAULT_COMPRESSION: -1 }, CompressMethod: { DEFLATED: 8 },
 MemLevel: { MEM_LEVEL_DEFAULT: 8 }, CompressStrategy: { COMPRESS_STRATEGY_DEFAULT_STRATEGY: 0 },
 CompressFlushMode: { NO_FLUSH: 0, FINISH: 4 }, ReturnStatus: { OK: 0, STREAM_END: 1 },
 createZipSync() {
  let native, closed = false, state, totalOut = 0
  const pending = []
  function start(factory) {
   native = factory()
   native.on('data', bytes => pending.push(bytes))
   return 0
  }
  async function transform(stream, flush) {
   if (!closed) {
    const input = Buffer.from(stream.nextIn, 0, stream.availableIn)
    await new Promise((resolve, reject) => {
     const fail = error => reject(error)
     native.once('error', fail)
     const done = error => {
      native.removeListener('error', fail)
      if (error) reject(error)
      else resolve()
     }
     if (flush === 4) {
      native.once('end', done)
      native.end(input)
     } else native.write(input, done)
    })
    closed = flush === 4
   }
   const dest = new Uint8Array(stream.nextOut)
   let wrote = 0
   while (pending.length && wrote < dest.length) {
    const bytes = pending.shift()
    const count = Math.min(dest.length - wrote, bytes.length)
    dest.set(bytes.subarray(0, count), wrote)
    wrote += count
    if (count < bytes.length) pending.unshift(bytes.subarray(count))
   }
   totalOut += wrote
   state = { totalOut, availableIn: 0, availableOut: dest.length - wrote }
   return closed && !pending.length ? 1 : 0
  }
  return {
   async deflateInit2() { return start(createGzip) }, async inflateInit2() { return start(createGunzip) },
   async compressBound(size) { return size + 128 + Math.ceil(size / 64) },
   deflate: transform, inflate: transform, async getZStream() { return state },
   async deflateEnd() { native.destroy() }, async inflateEnd() { native.destroy() },
  }
 },
} }
const backupGzip = evaluate('BackupGzipStream', name => ({
 '@kit.ArkTS': arkTS, '@kit.BasicServicesKit': zlibKit, './BackupDocumentJson': backupDoc,
})[name])

test('streaming gzip sends the last input before finishing and verifies the gzip size', async () => {
 let discardFirstChunk = false
 const stream = evaluate('BackupGzipStream', name => ({
  '@kit.ArkTS': arkTS,
  '@kit.BasicServicesKit': { zlib: { ...zlibKit.zlib, createZipSync() {
   const zip = zlibKit.zlib.createZipSync()
   let first = true
   return { ...zip, async deflate(input, flush) {
    // The device emitted a successful empty gzip when the first input was supplied with FINISH.
    const discard = first && (flush === zlibKit.zlib.CompressFlushMode.FINISH || discardFirstChunk)
    first = false
    return zip.deflate(discard ? { ...input, availableIn: 0 } : input, flush)
   } }
  } } },
 })[name])
 const body = new backupDoc.BackupJsonStringChunks(['{"readingProgress":"第37页"}'])
 assert.equal(gunzipSync(Buffer.from(await stream.compressBackupGzip(body))).toString(), body.slice(0, body.length))
 discardFirstChunk = true
 await assert.rejects(stream.compressBackupGzip(body), /backup_compress_failed/)
})

const format = evaluate('BackupFileFormat', name => ({
 '@kit.ArkTS': arkTS, '@kit.CoreFileKit': { fileIo: fileIoBytes },
 '@kit.BasicServicesKit': zlibKit, './BackupDocumentJson': backupDoc, './BackupGzipStream': backupGzip,
 '@kit.CryptoArchitectureKit': { cryptoFramework: { createMd() {
  const hash = crypto.createHash('sha256')
  return { updateSync: ({ data }) => hash.update(data), digestSync: () => ({ data: hash.digest() }) }
 } } },
})[name])

test('local publication uses the granted create mode and leaves the old backup on rename failure', async t => {
 const root = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-publish-grant-'))
 t.after(() => fs.rmSync(root, { recursive: true, force: true }))
 const destination = path.join(root, 'fixture.komabk')
 let failRename = false
 const fileIo = { ...fileIoBytes,
  open: async (target, mode) => {
   if (target.endsWith('.tmp') && mode !== (fs.constants.O_CREAT | fs.constants.O_RDWR)) {
    throw Object.assign(new Error('grant rejects creation mode'), { code: 13900001 })
   }
   return fileIoBytes.open(target, mode)
  },
  rename: async (from, to) => {
   if (failRename) throw new Error('fixture rename failure')
   await fileIoBytes.rename(from, to)
  },
 }
 const { publishBackupFile } = evaluate('BackupFileFormat', name => ({
  '@kit.ArkTS': arkTS, '@kit.CoreFileKit': { fileIo }, '@kit.BasicServicesKit': zlibKit,
  './BackupDocumentJson': backupDoc, './BackupGzipStream': backupGzip,
 })[name] ?? {})
 const content = value => exactBytes(Buffer.from(value))
 await publishBackupFile(destination, content('old snapshot'))
 failRename = true
 await assert.rejects(publishBackupFile(destination, content('new snapshot')), /fixture rename failure/)
 assert.equal(fs.readFileSync(destination, 'utf8'), 'old snapshot')
 assert.deepEqual(fs.readdirSync(root), ['fixture.komabk'])
})

function backupPreviewReader(read = fileIoBytes.read) {
 return evaluate('LegacyBackupPreview', name => ({
  '@kit.CoreFileKit': { fileIo: { ...fileIoBytes, read } },
  './BackupDocumentJson': backupDoc,
  '@kit.ArkTS': { util: { TextDecoder: { create(label, options) {
   const decoder = new TextDecoder(label, options)
   return { decodeToString: (bytes, options) => decoder.decode(bytes, options) }
  } } } },
 })[name])
}

function legacyPreview(read = fileIoBytes.read) {
 return backupPreviewReader(read).readLegacyBackupPreviewJson
}

test('large backup document parses by field and array entry and rejects malformed contents', async () => {
 const { BackupJsonStringChunks, parseBackupDocumentJson } = evaluate('BackupDocumentJson', () => {}, { parse(value) {
  assert.ok(value.length < 1024 * 1024, 'parse each entry without materializing the entire document')
  return JSON.parse(value)
 } })
 const largeText = '頁"\\},]'.repeat(60_000)
 const document = { schemaVersion: 4, sourcePackages: [{ bytes: largeText }, { bytes: largeText }],
  customCovers: [{ data: largeText }],
  libraryStore: JSON.stringify({ comics: [{ title: ('字\\👀"\u0000').repeat(200_000) }] }),
  readingProgress: '{"progress":[]}' }
 assert.deepEqual(await parseBackupDocumentJson(JSON.stringify(document)), document)
 const library = { comics: Array.from({ length: 600 }, (_, id) => ({ id, title: '字\\👀'.repeat(450) })) }
 const segmented = await parseBackupDocumentJson(JSON.stringify({
  ...document, libraryStore: JSON.stringify(library),
 }), false, true)
 assert.ok(segmented.libraryStore instanceof BackupJsonStringChunks)
 assert.deepEqual(await parseBackupDocumentJson(segmented.libraryStore, false), library)
 for (const corrupt of ['{"libraryStore":"\\x"}', '{"sourcePackages":[{},]}', '{"sourcePackages":[{"k":[1}}]}',
  '{"readingProgress":"{}"} {}', '{"schemaVersion":4,}', '{"libraryStore":"\\uXYZA"}']) {
  await assert.rejects(parseBackupDocumentJson(corrupt))
 }
})

test('backup preview lets timers run while scanning one large embedded asset', async () => {
 let timerRan = false
 const asset = ('頁"\\},]').repeat(256 * 1024)
 const document = { sourcePackages: [{ bytes: asset }] }
 const { parseBackupDocumentJson } = evaluate('BackupDocumentJson', () => {}, { parse(value) {
  if (value.length >= asset.length) assert.equal(timerRan, true)
  return JSON.parse(value)
 } })
 const timer = setTimeout(() => { timerRan = true }, 0)
 try {
  assert.deepEqual(await parseBackupDocumentJson(JSON.stringify(document)), document)
 } finally {
  clearTimeout(timer)
 }
})

test('large legacy backup preview reads bounded chunks and retains metadata after the book payload', async t => {
 const root = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-backup-preview-'))
 t.after(() => fs.rmSync(root, { recursive: true, force: true }))
 const file = path.join(root, 'large.json')
 const fd = fs.openSync(file, 'w')
 try {
  fs.writeSync(fd, '{"libraryStore":"')
  const page = Buffer.alloc(64 * 1024, 'a')
  for (let i = 0; i < 2048; i++) fs.writeSync(fd, page)
  fs.writeSync(fd, '","readingProgress":"{}","exportedAt":42,"schemaVersion":3,"settings":{"exportedAt":99}}')
 } finally {
  fs.closeSync(fd)
 }
 let totalBytes = 0
 const preview = legacyPreview(async (fd, buffer) => {
  assert.ok(buffer.byteLength <= 64 * 1024)
  const size = await fileIoBytes.read(fd, buffer)
  totalBytes += size
  return size
 })
 assert.deepEqual(JSON.parse(await preview(file)), {
  libraryStore: '', readingProgress: '', exportedAt: 42, schemaVersion: 3,
 })
 assert.equal(totalBytes, fs.statSync(file).size)
})

test('legacy backup metadata survives split UTF-8 and escapes, and corrupt files are rejected', async t => {
 const root = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-backup-preview-'))
 t.after(() => fs.rmSync(root, { recursive: true, force: true }))
 const file = path.join(root, 'legacy.koma-backup')
 const preview = legacyPreview(async (fd, buffer) => fs.readSync(fd, Buffer.from(buffer), 0, 7))
 const encrypted = evaluate('BackupEncryptionService', name => ({
  '@kit.ArkTS': arkTS, '@kit.CryptoArchitectureKit': { cryptoFramework: {} },
  '../i18n/AppStrings': { AppStrings: { get: key => key } }, './BackupFileFormat': format, './BackupDocumentJson': backupDoc,
 })[name])
 const aad = encrypted.backupEncryptedAad(4)
 const envelope = {
  ...aad, createdAt: 42, kdf: { id: aad.kdfId, iterations: 600000, salt: 'salt' },
  nonce: 'nonce', tag: 'tag', aad, payload: 'contains \"quotes\", a \\ and 漫画🐈',
 }
 fs.writeFileSync(file, JSON.stringify(envelope))
 assert.equal(encrypted.previewEncryptedBackupEnvelope(await preview(file)).exportedAt, 42)
 fs.writeFileSync(file, JSON.stringify({ ...envelope, aad: { ...aad, unexpected: 1 } }))
 await assert.rejects(async () => encrypted.previewEncryptedBackupEnvelope(await preview(file)), /backup_invalid_encrypted_envelope/)
 for (const malformed of ['{"readingProgress": "a\\u123X"}', '{"libraryStore":"abc', '{"unknown":[0,]}', '{} {}']) {
  fs.writeFileSync(file, malformed)
  await assert.rejects(preview(file), /backup_invalid_legacy_preview/)
 }
})

function load(overrides = {}) {
 const fileIo = {
  AccessModeType: { WRITE: fs.constants.W_OK },
  access: async p => fs.existsSync(p),
  mkdir: async (p, recursive) => fs.promises.mkdir(p, { recursive }),
  listFile: p => fs.promises.readdir(p), stat: p => fs.promises.stat(p),
  copyFile: (a, b) => fs.promises.copyFile(a, b), rename: (a, b) => fs.promises.rename(a, b),
  OpenMode: { READ_WRITE: fs.constants.O_RDWR }, open: async (p, mode) => ({ fd: fs.openSync(p, mode) }),
  fsync: async fd => fs.fsyncSync(fd), close: async file => fs.closeSync(file.fd),
  unlink: p => fs.promises.unlink(p), ...overrides,
 }
 const hash = { hash: async p => crypto.createHash('sha256').update(await fs.promises.readFile(p)).digest('hex') }
 const requireMock = name => name === '@kit.CoreFileKit' ? { fileIo, hash } :
  name === './BackupFileFormat' ? format :
  name === '@kit.ArkTS' ? { taskpool: { Task: class { constructor(worker, ...args) { this.worker = worker; this.args = args } },
   Priority: { LOW: 0 }, execute: task => task.worker(...task.args) } } :
  name === './LegacyBackupPreviewWorker' ? evaluate('LegacyBackupPreviewWorker', () => backupPreviewReader()) :
  name === '../diagnostics/DiagnosticLogger' ? { DiagnosticLogger: { exception() {} } } :
  name === './KomaContentStorage' ? { ensureKomaContentStorageBase: async context => context.publicBase,
   komaContentStorageBase: context => context.publicBase } : {}
 return evaluate('BackupLocalStorage', requireMock)
}
test('shared automatic retention rotates scheduled encrypted backups and protects manual and unreadable backups', async t => {
 const root = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-backup-rotation-'))
 t.after(() => fs.rmSync(root, { recursive: true, force: true }))
 const write = async (name, at, encrypted) => fs.writeFileSync(path.join(root, name),
  Buffer.from(await format.encodeBackupFile('{}', { exportedAt: at, encrypted })))
 await write('koma-backup-1000.komabk', 1000, false)
 await write('koma-backup-2000.komabk', 2000, false)
 await write('koma-backup-100.komabk', 100, true)
 await write('koma-auto-2100-2101.komabk', 2100, true)
 await write('keep-manually.komabk', 200, false)
 fs.writeFileSync(path.join(root, 'koma-backup-400.json'),
  JSON.stringify({ schemaVersion: 3, libraryStore: '{}', readingProgress: '{}' }))
 fs.writeFileSync(path.join(root, 'koma-backup-300.json'), '{"libraryStore":')
 assert.equal(await load().pruneLocalBackupHistory(root, 1), 3)
 assert.deepEqual(fs.readdirSync(root).sort(),
  ['keep-manually.komabk', 'koma-auto-2100-2101.komabk', 'koma-backup-100.komabk', 'koma-backup-300.json'])
})
test('migrate preserves old backups, resolves conflicting names, and does not repeat deleted records', async t => {
 const root = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-backup-test-')); t.after(() => fs.rmSync(root, { recursive: true, force: true }))
 const priv = path.join(root, 'private'), pub = path.join(root, 'public')
 fs.mkdirSync(path.join(priv, 'backups'), { recursive: true }); fs.mkdirSync(path.join(pub, 'backups'), { recursive: true })
 fs.writeFileSync(path.join(priv, 'backups', 'same.json'), 'old'); fs.writeFileSync(path.join(pub, 'backups', 'same.json'), 'new')
 fs.writeFileSync(path.join(priv, 'backups', 'protected.koma-backup'), 'encrypted')
 const compressed = await format.encodeBackupFile('{"readingProgress":"18-5"}', { exportedAt: 100, encrypted: false })
 fs.writeFileSync(path.join(priv, 'backups', 'compressed.komabk'), Buffer.from(compressed))
 const { migrateLocalBackups } = load(); await migrateLocalBackups(priv, pub)
 assert.equal(fs.readFileSync(path.join(pub, 'backups', 'same.json'), 'utf8'), 'new')
 assert.equal(fs.readFileSync(path.join(pub, 'backups', 'same-2.json'), 'utf8'), 'old')
 assert.equal(fs.readFileSync(path.join(pub, 'backups', 'protected.koma-backup'), 'utf8'), 'encrypted')
 assert.deepEqual(fs.readFileSync(path.join(pub, 'backups', 'compressed.komabk')), Buffer.from(compressed))
 assert.deepEqual(fs.readdirSync(path.join(priv, 'backups')), [])
 fs.unlinkSync(path.join(pub, 'backups', 'same-2.json')); await migrateLocalBackups(priv, pub)
 assert.equal(fs.existsSync(path.join(pub, 'backups', 'same-2.json')), false)
})
test('interrupted copy keeps all originals and retry completes', async t => {
 const root = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-backup-test-')); t.after(() => fs.rmSync(root, { recursive: true, force: true }))
 const priv = path.join(root, 'private'), pub = path.join(root, 'public'); fs.mkdirSync(path.join(priv, 'backups'), { recursive: true })
 fs.writeFileSync(path.join(priv, 'backups', 'a.json'), 'first'); fs.writeFileSync(path.join(priv, 'backups', 'b.json'), 'second')
 let count = 0; const broken = load({ copyFile: async (a, b) => { if (++count === 2) throw new Error('disk full'); await fs.promises.copyFile(a, b) } })
 await assert.rejects(broken.migrateLocalBackups(priv, pub), /disk full/)
 assert.deepEqual(fs.readdirSync(path.join(priv, 'backups')).sort(), ['a.json', 'b.json'])
 await load().migrateLocalBackups(priv, pub)
 assert.equal(fs.readFileSync(path.join(pub, 'backups', 'a.json'), 'utf8'), 'first')
 assert.equal(fs.readFileSync(path.join(pub, 'backups', 'b.json'), 'utf8'), 'second')
 assert.deepEqual(fs.readdirSync(path.join(priv, 'backups')), [])
})
test('a corrupt copy is rejected without deleting its original', async t => {
 const root = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-backup-test-')); t.after(() => fs.rmSync(root, { recursive: true, force: true }))
 const priv = path.join(root, 'private'), pub = path.join(root, 'public'); fs.mkdirSync(path.join(priv, 'backups'), { recursive: true })
 fs.writeFileSync(path.join(priv, 'backups', 'a.json'), 'original')
 const broken = load({ copyFile: async (_a, b) => fs.promises.writeFile(b, 'corrupt') })
 await assert.rejects(broken.migrateLocalBackups(priv, pub), /backup_migration_copy_mismatch/)
 assert.equal(fs.readFileSync(path.join(priv, 'backups', 'a.json'), 'utf8'), 'original')
 await load().migrateLocalBackups(priv, pub)
 assert.equal(fs.readFileSync(path.join(pub, 'backups', 'a.json'), 'utf8'), 'original')
})
test('compressed files retain unicode and exact positions and reject corrupt gzip', async () => {
 const payload = JSON.stringify({ chapters: Array.from({ length: 200 }, () => ({ title: '漫画🐈', page: 37 })) })
 const plain = await format.encodeBackupFile(payload, { exportedAt: 100, encrypted: false })
 assert.ok(plain.byteLength < Buffer.byteLength(payload))
 assert.deepEqual(format.readBackupFileHeader(plain.slice(0, 16)), { exportedAt: 100, encrypted: false })
 assert.equal(gunzipSync(Buffer.from(plain.slice(16))).toString(), payload)
 assert.equal(await format.decodeBackupFile(plain), payload)
 assert.equal(await format.decodeBackupFile(exactBytes(Buffer.from(payload))), payload)
 await assert.rejects(format.decodeBackupFile(plain.slice(0, -1)))
})

test('large backup file slots preserve the old format and decode across gzip and UTF-8 boundaries', async t => {
 const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-backup-stream-'))
 t.after(() => fs.rmSync(directory, { recursive: true, force: true }))
 const filename = path.join(directory, 'large.komabk')
 const doc = { schemaVersion: 3, libraryStore: '字'.repeat(65_535) + '🧭\n"' + 'b'.repeat(900_000),
  readingProgress: '{"pages":[]} ', sourcePackages: [{ name: '旧书源', settings: ['cat', true] }] }
 const bytes = await format.encodeBackupFile(JSON.stringify(doc), { exportedAt: 100, encrypted: false })
 assert.deepEqual(JSON.parse(gunzipSync(Buffer.from(bytes.slice(16))).toString()), doc)
 fs.writeFileSync(filename, Buffer.from(bytes))
 const selected = await format.readBackupRestorePayload(filename)
 assert.deepEqual(selected.header, { exportedAt: 100, encrypted: false })
 assert.equal(selected.fingerprint, crypto.createHash('sha256').update(Buffer.from(bytes)).digest('hex'))
 assert.equal(selected.size, bytes.byteLength)
 assert.deepEqual(await backupDoc.parseBackupDocumentJson(selected.payload, false), doc)
 const damaged = Buffer.from(bytes.slice(0))
 damaged[damaged.length - 8] ^= 1
 fs.writeFileSync(filename, damaged)
 await assert.rejects(format.readBackupRestorePayload(filename))
})

test('file preview counts large assets without retaining them and validates the skipped JSON through EOF', async t => {
 const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-backup-projection-'))
 t.after(() => fs.rmSync(directory, { recursive: true, force: true }))
 const file = path.join(directory, 'backup.komabk')
 const { projectBackupPreviewJson } = backupPreviewReader()
 const asset = 'b'.repeat(3 * 1024 * 1024) + '封面"\\'
 const libraryStore = JSON.stringify({ comics: [{ id: '漫画', title: 'a'.repeat(128 * 1024) + '頁🧭' }] })
 const readingProgress = JSON.stringify({ progress: [{ comicId: '漫画' }] })
 const retained = { schemaVersion: 3, libraryStore, readingProgress, settings: { readerMode: 'vertical' } }
 const raw = JSON.stringify({
  ...retained, sourcePackages: [{ bytes: asset }, { bytes: asset }], customCovers: [{ bytes: asset }],
  localLibraryMetadata: [{ label: asset }],
 })
 const gzipFile = text => Buffer.concat([
  Buffer.from(format.allocateBackupFile({ exportedAt: 100, encrypted: false }, 0)), gzipSync(text),
 ])
 const bytes = gzipFile(raw)
 fs.writeFileSync(file, bytes)
 const result = await format.readBackupFileText(file, projectBackupPreviewJson)
 assert.equal(result.fingerprint, crypto.createHash('sha256').update(bytes).digest('hex'))
 assert.equal(result.payload.sourcePackageCount, 2)
 assert.ok(result.payload.json.length < 140 * 1024)
 assert.deepEqual(await backupDoc.parseBackupDocumentJson(result.payload.json, false), retained)
 fs.writeFileSync(file, gzipFile(raw.replace('封面', '\\q封面')))
 await assert.rejects(format.readBackupFileText(file, projectBackupPreviewJson), /backup_content_invalid/)
 fs.writeFileSync(file, gzipFile(raw + '{}'))
 await assert.rejects(format.readBackupFileText(file, projectBackupPreviewJson))
})
const mihon = evaluate('MihonBackupReader', name => ({
 './MihonProtoReader': evaluate('MihonProtoReader', () => arkTS), './BackupGzipStream': backupGzip,
})[name])

test('Mihon backup retains history-only works and exact chapter and source identities', async () => {
 function varint(value) {
  let remaining = BigInt.asUintN(64, BigInt(value))
  const bytes = []
  while (remaining > 127n) {
   bytes.push(Number(remaining & 127n) | 128)
   remaining >>= 7n
  }
  return Buffer.from([...bytes, Number(remaining)])
 }
 const field = (n, value) => Buffer.concat([varint(n * 8), varint(value)])
 function message(n, ...parts) {
  const bytes = Buffer.concat(parts.map(value => Buffer.from(value)))
  return Buffer.concat([varint(n * 8 + 2), varint(bytes.length), bytes])
 }
 const sourceId = 9223372036854775806n
 const time = 1794759125903
 const url = '/work/chapter-16?edition=alternate'
 const work = message(1, field(1, sourceId), message(2, '/work'), message(3, '備份漫畫'),
  message(16, message(1, url), message(2, '第16話'), field(5, 1), field(6, 8)),
  message(17, varint(8), varint(3)), field(17, 5), field(100, 0),
  message(104, message(1, url), field(2, time)), message(110, '讀者筆記'))
 const source = message(101, field(2, sourceId))
 const category = message(2, message(1, '自訂分類'), field(2, 8), field(3, 42))
 const backup = await mihon.readMihonBackup(exactBytes(gzipSync(Buffer.concat([work, source, category]))))
 assert.equal(backup.works[0].favorite, false)
 assert.deepEqual(backup.works[0].categoryIds, ['8', '3', '5'])
 assert.deepEqual(backup.categories, [{ name: '自訂分類', order: 8, id: '42' }])
 assert.equal(backup.works[0].sourceId, '9223372036854775806')
 assert.deepEqual(backup.sources, [{ id: backup.works[0].sourceId, name: '' }])
 assert.equal(backup.works[0].notes, '讀者筆記')
 assert.equal(backup.works[0].chapters[0].pageIndex, 8)
 assert.equal(backup.works[0].chapters[0].bookmarked, true)
 assert.deepEqual(backup.works[0].history[0], { chapterUrl: url, readAt: time, readDuration: 0 })
 const longNotes = '跨块🧭'.repeat(70_000)
 const largeWork = message(1, field(1, sourceId), message(2, '/second'), message(110, longNotes))
 const seen = []
 const preview = await mihon.readMihonBackup(exactBytes(gzipSync(Buffer.concat([work, largeWork, source, category]))),
  item => seen.push([item.url, item.notes.length]))
 assert.deepEqual(seen, [['/work', '讀者筆記'.length], ['/second', longNotes.length]])
 assert.equal(preview.works.length, 0)
 assert.deepEqual(preview.categories, backup.categories)
 await assert.rejects(mihon.readMihonBackup(exactBytes(gzipSync(work.subarray(0, -1)))), /mihon_backup_truncated/)
})

test('Mihon import merges an existing edition and keeps a newer local reading position', () => {
 const models = evaluate('ComicModels', () => ({}))
 const appStrings = { AppStrings: { get: key => key } }
 const migration = evaluate('SourceMangaMigration', () => models)
 const { InMemoryLibraryStore } = evaluate('LibraryStore', name => ({
  './ComicModels': models, '../i18n/AppStrings': appStrings,
  '@kit.ArkTS': { util: { generateRandomUUID: require('node:crypto').randomUUID } },
  './LibrarySmartCategory': evaluate('LibrarySmartCategory', dep =>
   dep === './ComicModels' ? models : appStrings),
 })[name] ?? {})
 const planning = evaluate('MihonImportPlanning', name => ({
  './ComicModels': models, './MangaWebLink': evaluate('MangaWebLink', () => ({})),
  './MangaDetailModels': evaluate('MangaDetailModels', () => ({})),
  './SourceMangaMigration': migration, '../i18n/AppStrings': appStrings,
  '../sourceRuntime/MihonSourceIdentity': evaluate('../sourceRuntime/MihonSourceIdentity', () => ({})),
  '../deviceSync/DeviceSyncWire': { syncDigest: value => crypto.createHash('sha256').update(value).digest('hex') },
 })[name] ?? {})
 const work = {
  sourceId: '8212829630734804062', url: '/work/17', title: 'Original title',
  coverUrl: 'https://img.example/work/17.jpg',
  notes: 'Imported note', author: 'Original author', genres: [], status: 1, favorite: true,
  addedAt: 10, modifiedAt: 50, categoryIds: ['0', '8'], tracking: [],
  chapters: [{ url: '/work/17/chapter/6', title: 'Chapter 6', number: 6, scanlator: '', read: true,
   bookmarked: true, pageIndex: 4, fetchedAt: 0, uploadedAt: 0, sourceOrder: 1, modifiedAt: 50 }],
  history: [{ chapterUrl: '/work/17/chapter/6', readAt: 50, readDuration: 1 }],
 }
 const pending = { work, sourceName: 'Book source' }
 const offer = { id: 'original', name: 'Original', mihonSourceIds: [work.sourceId] }
 const legacy = { id: 'legacy', name: pending.sourceName }
 const source = { sourceId: offer.id, manifestName: offer.name, mihonImport: { sourceIds: [work.sourceId] } }
 assert.equal(planning.mihonSourceCandidate(pending, [], [legacy, offer]).id, offer.id)
 assert.equal(planning.mihonSourceCandidate(pending, [], [offer, { ...offer, id: 'copy' }]), undefined)
 assert.equal(planning.mihonSourceCandidate(pending, [], [legacy]).id, legacy.id)
 assert.equal(planning.mihonSourceCandidate(pending, [], [{ ...legacy, mihonSourceIds: ['123'] }]), undefined)
 for (const enabled of [false, true]) {
  assert.equal(planning.mihonSourceCandidate(pending, [{ ...source, enabled }], []).enabled, enabled)
 }
 const library = new InMemoryLibraryStore()
 const category = library.createCustomCategory('Local category')
 const existing = planning.mihonPlaceholder({ id: 'retained-id', work, categoryIds: [category.id], sourceName: 'Book source' })
 existing.sourceRuntimeId = 'books'
 existing.personalNotes = 'Local note'
 existing.sourcePath = 'source://books/work:17'
 existing.subtitle = 'Locally cached description'
 library.upsertComic(existing)
 const current = { comicId: existing.id, chapterId: work.chapters[0].url, pageIndex: 9, totalPages: 20,
  progressRatio: 0.5, completed: false, updatedAt: 100 }
 const snapshot = { progress: [current], sourceHistory: [], chapterStates: [{
  comicId: existing.id, chapterId: current.chapterId, position: current, isRead: false, bookmarked: false, updatedAt: 100,
 }] }
 const backup = { works: [work], sources: [{ id: work.sourceId, name: 'Book source' }],
  categories: [{ id: '4', name: 'First category', order: 0 },
   { id: '8', name: 'Unassigned category', order: 1 },
   { id: '9', name: 'Later category', order: 8 }] }
 for (let round = 0; round < 2; round++) {
  const merged = planning.importMihonWorks(backup, library)
  assert.equal(planning.mergeMihonReading(snapshot, merged), 0)
 }
 assert.equal(library.listComics().length, 1)
 const result = library.getComic(existing.id)
 assert.equal(result.title, 'Original title')
 assert.equal(result.subtitle, 'Locally cached description')
 assert.equal(result.personalNotes, 'Local note')
 const categoryById = new Map(library.listCustomCategories().map(row => [row.id, row.name]))
 assert.deepEqual(result.categoryIds.map(id => categoryById.get(id)).sort(),
  ['First category', 'Later category', 'Local category'])
 assert.equal(categoryById.size, 4)
 const longNames = new InMemoryLibraryStore()
 const prefix = '同名分类的相同前缀'.repeat(6)
 const twoGroups = { ...backup, works: [{ ...work, categoryIds: ['0'] },
  { ...work, url: '/work/other', title: 'Second title', categoryIds: ['8'] }],
  categories: [{ id: '4', name: prefix + '甲', order: 0 }, { id: '9', name: prefix + '乙', order: 8 }] }
 planning.importMihonWorks(twoGroups, longNames)
 const groups = longNames.listCustomCategories().map(row => row.id)
 assert.equal(new Set(groups).size, 2)
 const memberships = () => longNames.listComics().map(comic => comic.categoryIds[0]).sort()
 assert.deepEqual(memberships(), groups.sort())
 planning.importMihonWorks(twoGroups, longNames)
 assert.deepEqual(memberships(), groups)
 assert.equal(longNames.listCustomCategories().length, 2)
 assert.equal(library.listMihonImports()[0].work.chapters[0].pageIndex, 4)
 assert.deepEqual(snapshot.progress, [current])
 assert.equal(snapshot.chapterStates[0].bookmarked, false)
 const differentLanguage = new InMemoryLibraryStore()
 differentLanguage.upsertComic(existing)
 const originalIdentity = { sourceIds: [work.sourceId], work: { pathPrefix: '/work/', idPrefix: 'localized:' } }
 const identities = new Map([['localized-books', originalIdentity]])
 const missing = planning.importMihonWorks(backup, differentLanguage, identities)[0]
 assert.equal(missing.record.targetComicId, undefined)
 assert.equal(missing.target.sourceRuntimeId, 'mihon:' + work.sourceId)
 differentLanguage.upsertComic({ ...existing, id: 'correct-language', sourceRuntimeId: 'localized-books',
  remoteResourceId: 'localized:17' })
 const localized = planning.importMihonWorks(backup, differentLanguage, identities)[0]
 assert.equal(localized.record.targetComicId, 'correct-language')
 assert.equal(localized.identity, originalIdentity)
 assert.equal(differentLanguage.getComic(missing.record.id), undefined)
 assert.ok(differentLanguage.getComic(existing.id))
 const sameName = { id: 'unrelated-edition', sourceId: 'books', title: work.title,
  url: 'https://book.example/work/54', coverUrl: 'https://img.example/work/54.jpg' }
 assert.equal(planning.pickMihonSourceWork(work, [sameName]), undefined)
 const onOriginalSite = { ...sameName, id: 'matching-edition', url: 'https://book.example/work/17' }
 assert.equal(planning.pickMihonSourceWork(work, [sameName, onOriginalSite]), onOriginalSite)
 assert.equal(planning.pickMihonSourceWork(work, [onOriginalSite, { ...onOriginalSite, id: 'second-edition' }]), undefined)
 const aliased = { ...work, title: '學生會也有洞！', description: '簡介提到另一部作品\n***别名**：腦洞學生會*' }
 const shelfEdition = { ...result, title: '腦洞學生會', sourceRuntimeId: 'another-source' }
 const otherWork = { ...result, title: '另一部作品' }
 const unresolved = planning.mihonPlaceholder({ id: 'unresolved', work: aliased, categoryIds: [], sourceName: 'Imported source' })
 assert.deepEqual(planning.suggestedMihonShelfWorks(aliased, [otherWork, unresolved, shelfEdition]), [shelfEdition])
 assert.equal(planning.matchingMihonShelfWork(aliased, 'Book source', [shelfEdition]), undefined)
 const readChapter = { ...work.chapters[0], title: '第6話 続き', read: false }
 const appendix = { ...readChapter, url: '/work/17/appendix/6', title: '附錄6', pageIndex: 0 }
 const chapterProgress = { ...aliased, favorite: false, chapters: [readChapter, appendix] }
 const from = { id: 'unresolved', work: chapterProgress, categoryIds: [], sourceName: 'Imported source' }
 const shelfChapter = { ...result.chapters[0], id: 'serial-6', title: '06話（17P）', pageCount: 17 }
 const shelfVolume = { ...shelfChapter, id: 'volume-6', title: '06卷（174P）', volumeNumber: '06', pageCount: 174 }
 shelfEdition.chapters = [shelfVolume, shelfChapter]
 const resumed = { progress: [], sourceHistory: [], chapterStates: [] }
 planning.mergeMihonReading(resumed, [{ record: from, target: shelfEdition, sameEdition: false }])
 assert.equal(resumed.progress[0].chapterId, 'serial-6')
 assert.equal(resumed.progress[0].pageIndex, 0)
 assert.equal(from.work.chapters[0].pageIndex, 4)
 const savedPage = { ...resumed.progress[0], pageIndex: 11, updatedAt: 10 }
 const currentEdition = { progress: [{ ...savedPage, chapterId: 'older-chapter', updatedAt: 30 }], sourceHistory: [],
  chapterStates: [{ comicId: shelfEdition.id, chapterId: shelfChapter.id, updatedAt: 10, position: savedPage }] }
 planning.mergeMihonReading(currentEdition, [{ record: from, target: shelfEdition, sameEdition: false }])
 assert.equal(currentEdition.progress[0].chapterId, 'serial-6')
 assert.equal(currentEdition.progress[0].pageIndex, 11)
 assert.equal(currentEdition.progress[0].updatedAt, 50)
 const exactChapter = { ...shelfChapter, id: 'chapter:example:17:20' }
 const samePage = { ...shelfEdition, chapters: [exactChapter] }
 const exact = { progress: [], sourceHistory: [], chapterStates: [] }
 const exactImport = { record: from, target: samePage, sameEdition: true,
  identity: { sourceIds: [work.sourceId], work: { pathPrefix: '/', idPrefix: '/' }, samePageOrder: true,
   chapter: { pathPrefix: '/work/', pathSuffix: '/chapter/6', idPrefix: '', targetIdSegment: 2 } } }
 planning.mergeMihonReading(exact, [exactImport])
 assert.equal(exact.progress[0].chapterId, exactChapter.id)
 assert.equal(exact.progress[0].pageIndex, 4)
 const fallback = { ...exact.progress[0], pageIndex: 0, pageId: undefined, totalPages: 0 }
 exact.progress = [fallback]
 exact.chapterStates[0].position = fallback
 planning.mergeMihonReading(exact, [exactImport])
 assert.equal(exact.progress[0].pageIndex, 4)
 const later = { ...fallback, updatedAt: fallback.updatedAt + 1, pageIndex: 1, totalPages: 17 }
 exact.progress = [later]
 exact.chapterStates[0].position = later
 planning.mergeMihonReading(exact, [exactImport])
 assert.equal(exact.progress[0].pageIndex, 1)
})

test('Mihon package rules map the saved path and reject foreign addresses or traversal', () => {
 const identity = evaluate('../sourceRuntime/MihonSourceIdentity', () => ({}))
 const source = { sourceIds: ['7289707411592168382'],
  work: {pathPrefix: '/detail/', pathSuffix: '.html', idPrefix: 'bilimanga:'},
  chapter: {pathPrefix: '/read/', pathSuffix: '.html', idPrefix: 'bilimanga-read:', idSuffix: '.html'} }
 assert.equal(identity.validMihonSourceIdentity(source), true)
 assert.equal(identity.validMihonSourceIdentity({...source, sourceIds: [7289707411592168382]}), false)
 assert.equal(identity.mihonPathIdentity('/detail/917.html', source.work), 'bilimanga:917')
 assert.equal(identity.mihonPathIdentity('/read/917/73015.html', source.chapter), 'bilimanga-read:917/73015.html')
 const query = {pathPrefix: '/comic.php?id=', idPrefix: 'comic:'}
 const bare = {pathPrefix: '', idPrefix: 'comic:'}
 assert.equal(identity.validMihonSourceIdentity({...source, work: query}), true)
 assert.equal(identity.validMihonSourceIdentity({...source, work: bare}), true)
 assert.equal(identity.mihonPathIdentity('/comic.php?id=42', query), 'comic:42')
 assert.equal(identity.mihonPathIdentity('old-site-slug', bare), 'comic:old-site-slug')
 assert.equal(identity.mihonPathIdentity('/comic.php?id=42&next=43', query), undefined)
 assert.equal(identity.mihonPathIdentity('https://other.example/42', bare), undefined)
 const absolute = {pathPrefix: 'https://book.example/comics/', idPrefix: 'book:'}
 assert.equal(identity.validMihonSourceIdentity({...source, work: absolute}), true)
 assert.equal(identity.mihonPathIdentity('https://book.example/comics/42', absolute), 'book:42')
 assert.equal(identity.mihonPathIdentity('https://book.example.fake/comics/42', absolute), undefined)
 assert.equal(identity.mihonPathIdentity('https://book.example/comics/../42', absolute), undefined)
 assert.equal(identity.mihonPathIdentity('42,1', bare), 'comic:42,1')
 const photo = {pathPrefix: '/photo/', idPrefix: '', pathIdSegment: 0, targetIdSegment: 2}
 assert.equal(identity.mihonPathIdentity('/photo/1478353', photo), '1478353')
 assert.equal(identity.mihonPathIdentity('/photo/1478353/', photo), '1478353')
 const catalog = { sourceIds: ['5724751873601868259'], work: { pathPrefix: '/comic/', idPrefix: 'manga:' },
  chapter: { pathPrefix: '/user/page_direct?comic_id=', pathWorkIdSeparator: '&section_slot=0&chapter_slot=',
   idPrefix: '', targetIdSegment: 2 }, samePageOrder: true }
 const address = '/user/page_direct?comic_id=book&section_slot=0&chapter_slot=1242#最终章：再见'
 assert.equal(identity.validMihonSourceIdentity(catalog), true)
 assert.equal(identity.mihonChapterPathIdentity(address, 'manga:book', catalog), '1242')
 assert.equal(identity.mihonTargetChapterId('chapter:book:1242#最終章：再見', catalog.chapter), '1242')
 assert.equal(identity.mihonChapterPathIdentity(address, 'manga:another-book', catalog), undefined)
 assert.equal(identity.mihonChapterPathIdentity(address.replace('section_slot=0', 'section_slot=1'),
  'manga:book', catalog), undefined)
 for (const input of ['https://other.example/detail/917.html', '/detail/../917.html', '/detail/.html']) {
  assert.equal(identity.mihonPathIdentity(input, source.work), undefined)
 }
})

test('a Mihon link waits for existing writes and skips a closed detail', async () => {
 const { BackupRestoreActivity } = evaluate('BackupRestoreActivity', () => ({}))
 let finishWrite
 const writer = BackupRestoreActivity.runWrite(() => new Promise(resolve => { finishWrite = resolve }))
 let current = true
 const closed = BackupRestoreActivity.beginRestoreWhenIdle(() => current)
 const open = BackupRestoreActivity.beginRestoreWhenIdle()
 assert.equal(BackupRestoreActivity.isRestoring(), false)
 current = false
 finishWrite()
 await writer
 assert.equal(await closed, false)
 assert.equal(await open, true)
 assert.equal(BackupRestoreActivity.isRestoring(), true)
 BackupRestoreActivity.finishRestore()
})

test('a confirmed restore runs between CBZ chapter writes without failing the next chapter', async () => {
 const activity = evaluate('BackupRestoreActivity', () => ({}))
 const { BackupRestoreActivity } = activity
 const { OfflineDownloadRuntime } = evaluate('OfflineDownloadRuntime', name => {
  if (name === './BackupRestoreActivity') return activity
  if (name === '@reader-kit/core') return require('./reader_cancellation_fixture.cjs')(ts)
  throw Error('Unexpected import ' + name)
 })
 const order = []
 let finishChapter
 const chapterOne = OfflineDownloadRuntime.run('/downloads', 'old-work', 'one', async () => {
  order.push('old chapter started')
  await new Promise(resolve => { finishChapter = resolve })
  order.push('old chapter committed')
  return {}
 }, true)
 await Promise.resolve()
 assert.deepEqual(order, ['old chapter started'])
 assert.throws(() => BackupRestoreActivity.beginRestore(), /backup_restore_busy/)
 const restore = BackupRestoreActivity.beginRestoreWhenIdle()
 assert.equal(BackupRestoreActivity.isRestoring(), false)
 finishChapter()
 await chapterOne
 assert.equal(await restore, true)
 const chapterTwo = OfflineDownloadRuntime.run('/downloads', 'old-work', 'two', async () => {
  order.push('next chapter committed')
  return {}
 }, true)
 await Promise.resolve()
 assert.deepEqual(order, ['old chapter started', 'old chapter committed'])
 order.push('backup committed')
 BackupRestoreActivity.finishRestore()
 await chapterTwo
 assert.deepEqual(order, ['old chapter started', 'old chapter committed', 'backup committed', 'next chapter committed'])
})

test('a failed Mihon import lookup remembers its source and history retries the original address before search', async () => {
 const record = { id: 'original', sourceName: 'Old label', categoryIds: [],
  work: { sourceId: '5183325399429659419', url: '/book/12/', title: 'Saved work' } }
 const source = { sourceId: 'confirmed-source', displayName: 'Current label', enabled: true, capabilities: ['search'] }
 const entry = { sourceId: source.sourceId, manifestName: source.displayName, capabilities: source.capabilities,
  enabled: true, mihonImport: {
  sourceIds: [record.work.sourceId], work: { pathPrefix: '/book/', pathSuffix: '/', idPrefix: 'book:' },
 } }
 let presentationReads = 0
 const registry = { list: () => [entry], listInstalledSourceSummaries: () => {
  presentationReads++; return [source]
 }, lookup: () => ({ entry }) }
 let stored = [record]
 let available = false
 const requests = []
 let titleSearches = 0
 class Store {
  constructor(records = []) { this.records = records }
  listMihonImports() { return this.records.slice() }
  listMihonImportWorks() { return this.records.slice() }
  async prepareMihonImportWorks(read) {
   const works = await read()
   if (works === undefined) return false
   this.records = works
   return true
  }
  getMihonImportWork(id) { return this.records.find(record => record.id === id) }
  replaceMihonImports(records) { this.records = records.slice() }
  listComicSummaries() { return [] }
 }
 class Persistence {
  constructor(library) { this.library = library }
  persist() { stored = JSON.parse(JSON.stringify(this.library.records)) }
 }
 const identity = evaluate('../sourceRuntime/MihonSourceIdentity', () => ({}))
 const planning = evaluate('MihonImportPlanning', name => ({
  '../sourceRuntime/MihonSourceIdentity': identity,
  './MangaWebLink': evaluate('MangaWebLink', () => ({})),
 })[name] || {})
 let snapshotReads = 0
 const worker = evaluate('MihonImportWorker', name => ({
  './MihonImportPlanning': planning,
  './UserDataDatabase': { async openUserDataSnapshotDatabase() { return { async close() {} } } },
  './LibraryRdbStorage': { LibraryRdbStorage: class {
   someUnresolvedMihonWork(test) { return stored.some(row => !row.targetComicId && test(row)) }
   readMihonImportWorks() { snapshotReads++; return structuredClone(stored) }
  } },
  '@kit.PerformanceAnalysisKit': { hiTraceMeter: { startTrace() {}, finishTrace() {}, traceByValue() {} } },
 })[name] || {})
 const { MihonImportService } = evaluate('MihonImportService', name => ({
  './LibraryStore': { InMemoryLibraryStore: Store,
   libraryContents: source => source.listMihonImports(),
   replaceLibraryContents: (target, records) => target.replaceMihonImports(records) },
  './LibraryPersistence': { LibraryStorePersistenceService: Persistence, AppFilesLibraryStorePersistenceAdapter: class {} },
  './BackupRestoreActivity': { BackupRestoreActivity: { runWrite: fn => fn() } },
  '../sourceRuntime/SourceRuntimeAppRegistry': { appSourceRuntimeRegistry: registry },
  '../sourceRuntime/MihonSourceIdentity': identity,
  '../sourceRuntime/SourceLocalizedNames': { normalizeSourceLocalizedNames: names => names },
  '../state/SourceRuntimeState': { connectSourceRuntimeState: () => ({ revision: 1 }) },
  './MihonImportPlanning': planning,
  './MihonImportWorker': worker,
  '@kit.ArkTS': { taskpool: { execute: (task, ...args) => task(...args) } },
  './SourceMangaMigrationService': { async prepareMangaMigration(_registry, manga) {
   assert.equal(stored[0].matchedSourceId, source.sourceId)
   requests.push(manga)
   if (!available) throw new Error('temporarily unavailable')
   return { comic: { id: 'native-work' } }
  } },
  './SourceRuntimeError': { SourceRuntimeError: class extends Error {} },
  '../viewmodel/BrowseViewModel': { BrowseViewModel: class {
   async searchSource() { titleSearches++; return { manga: [] } }
  } },
  '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { info() {} } },
 })[name] || {})
 const live = new Store(stored)
 const service = new MihonImportService({ filesDir: '/mock' }, live)
 service.commit = async (links, bytes, sourceMatches) => {
  if (sourceMatches !== undefined) {
   assert.equal(links, undefined)
   assert.equal(bytes, undefined)
   assert.equal(sourceMatches.length, 1)
   assert.equal(sourceMatches[0].id, record.id)
   live.replaceMihonImports([{ ...record, matchedSourceId: sourceMatches[0].sourceId, linkedWork: sourceMatches[0].work }])
   new Persistence(live).persist()
   return { unmatchedChapters: 0 }
  }
  assert.equal(links.length, 1)
  assert.equal(links[0].id, record.id)
  assert.equal(links[0].verifiedEdition, true)
  assert.equal(links[0].identity, entry.mihonImport)
  const targetComicId = links[0].target.id
  live.replaceMihonImports([{ ...stored[0], targetComicId }])
  new Persistence(live).persist()
  return { unmatchedChapters: 0, targetComicId }
 }
 assert.equal(await service.matchUnresolved(undefined, true), true)
 assert.equal(snapshotReads, 1)
 assert.equal(presentationReads, 0)
 assert.equal(stored[0].matchedSourceId, source.sourceId)
 assert.equal(live.listMihonImports()[0].matchedSourceId, source.sourceId)
 assert.equal(stored[0].targetComicId, undefined)
 const unchanged = await worker.readMihonImportWorksTask({ filesDir: '/mock' }, {
  sources: [source], identities: new Map([[source.sourceId, entry.mihonImport]]),
 })
 assert.deepEqual(unchanged, { matches: [] }, 'a cold match with no changes must not return the work index to UI')
 await service.retryFromHistory(record.id, () => true)
 assert.equal(stored[0].matchedSourceId, source.sourceId)
 assert.equal(stored[0].targetComicId, undefined)
 available = true
 await service.retryFromHistory(record.id, () => true)
 assert.deepEqual(requests.map(({ id, sourceId, title }) => ({ id, sourceId, title })), Array.from({ length: 2 }, () => ({
  id: 'book:12', sourceId: source.sourceId, title: record.work.title,
 })))
 assert.equal(stored[0].targetComicId, 'native-work')
 assert.equal(titleSearches, 0)
 assert.deepEqual(stored[0].work, record.work)
})

if (process.env.KOMA_MIHON_BACKUP_FIXTURE) {
 test('read the supplied Mihon backup without mutating it or logging work titles', async () => {
  const archive = fs.readFileSync(process.env.KOMA_MIHON_BACKUP_FIXTURE)
  const decoded = await mihon.readMihonBackup(exactBytes(archive))
  assert.ok(decoded.works.length > 0)
  assert.ok(decoded.works.every(work => /^-?\d+$/.test(work.sourceId)))
  console.log('Mihon backup totals', {
   works: decoded.works.length, favorites: decoded.works.filter(work => work.favorite).length,
   sources: decoded.sources.length, categories: decoded.categories.length,
   unnamedSources: decoded.sources.filter(source => !source.name).length,
   chapters: decoded.works.reduce((count, work) => count + work.chapters.length, 0),
   nonzeroPages: decoded.works.reduce((count, work) => count + work.chapters.filter(chapter => chapter.pageIndex > 0).length, 0),
   history: decoded.works.reduce((count, work) => count + work.history.length, 0),
  })
 })
}
function backupEncryptionFixture() {
 let decryptedBytes
 const cryptoFramework = {
  CryptoMode: { ENCRYPT_MODE: 0, DECRYPT_MODE: 1 },
  createRandom: () => ({ generateRandomSync: size => ({ data: Uint8Array.from(crypto.randomBytes(size)) }) }),
  createCipher(algorithm) {
   assert.equal(algorithm, 'AES256|GCM|PKCS7')
   let cipher, encrypt
   return {
    async init(mode, key, params) {
     assert.equal(params.algName, 'GcmParamsSpec')
     assert.equal(params.authTag.data.length, 16)
     assert.ok(mode === 0 || mode === 1)
     encrypt = mode === 0
     cipher = (encrypt ? crypto.createCipheriv : crypto.createDecipheriv)('aes-256-gcm', key, params.iv.data)
     cipher.setAAD(params.aad.data)
     if (!encrypt) cipher.setAuthTag(params.authTag.data)
    },
    async doFinal({ data }) {
     const chunks = [cipher.update(data), cipher.final()]
     if (encrypt) chunks.push(cipher.getAuthTag())
     const result = Buffer.concat(chunks)
     if (!encrypt) decryptedBytes = result
     return { data: Uint8Array.from(result) }
    },
   }
  },
 }
 const kit = { cryptoFramework }
 const random = evaluate('../SecureRandom', () => kit)
 const encryption = evaluate('BackupEncryptionService', name => ({
  '@kit.ArkTS': arkTS, '@kit.CryptoArchitectureKit': kit, '../SecureRandom': random,
  './BackupFileFormat': format, './BackupDocumentJson': backupDoc,
  '../i18n/AppStrings': { AppStrings: { get: key => key } },
 })[name])
 const service = new encryption.BackupEncryptionService()
 service.deriveKey = async (secret, salt, iterations) => crypto.pbkdf2Sync(secret, salt, iterations, 32, 'sha256')
 return { encryption, service, decryptedCompressedBytes: () => decryptedBytes }
}

function indexedBackupFixture(fixture = backupEncryptionFixture(), read = fileIoBytes.read, documentCodec = backupDoc) {
 const encryptionKit = {
  ...fixture.encryption,
  BackupEncryptionService: class { constructor() { return fixture.service } },
 }
 const analysis = evaluate('BackupPreviewAnalysis', name => ({
  './BackupSelection': evaluate('BackupSelection', () => ({})),
  './BackupEncryptionService': encryptionKit, './BackupDocumentJson': documentCodec,
  './ApplicationSettingsBackupSchema': { checkedApplicationSettingsBackup: value => value, countApplicationSettings: () => 0 },
  './LibraryPersistence': { validateLibraryStoreDocument: value => assert.ok(Array.isArray(value.comics)) },
 })[name] ?? {})
 return evaluate('BackupIndexedFile', name => ({
  '@kit.ArkTS': arkTS, '@kit.CoreFileKit': { fileIo: { ...fileIoBytes, read } },
  '@kit.CryptoArchitectureKit': { cryptoFramework: { createMd() {
   const hash = crypto.createHash('sha256')
   return { updateSync: ({ data }) => hash.update(data), digestSync: () => ({ data: hash.digest() }) }
  } } },
  './BackupDocumentJson': documentCodec, './BackupPreviewAnalysis': analysis, './BackupEncryptionService': encryptionKit,
  './BackupFileFormat': format, './BackupGzipStream': backupGzip, './LegacyBackupPreview': backupPreviewReader(),
 })[name])
}

const { BackupRestoreAttachments } = evaluate('BackupRestoreAttachments', name => ({
 // CoreFileKit can return EEXIST for the staging parent on the second restore.
 '@kit.CoreFileKit': { fileIo: { ...fileIoBytes, async mkdir(p, recursive) {
  if (fs.existsSync(p)) throw Object.assign(Error('already exists'),{code:13900015})
  return fileIoBytes.mkdir(p,recursive)
 } } }, '@kit.ArkTS': arkTS,
})[name])

test('encrypted snapshots protect gzip bytes and still decrypt the legacy envelope', async t => {
 const { encryption, service, decryptedCompressedBytes } = backupEncryptionFixture()
 const payload = JSON.stringify({ readingProgress: '第18话 · 37页', libraryStore: crypto.randomBytes(96 * 1024).toString('base64') })
 const passphrase = 'fixture password'
 const { bytes: wrapped, exportedAt } = await service.encryptFile(payload, passphrase)
 assert.equal(format.readBackupFileHeader(wrapped.slice(0, 16)).encrypted, true)
 assert.equal(format.readBackupFileHeader(wrapped.slice(0, 16)).exportedAt, exportedAt)
 const decoded = await format.decodeBackupFile(wrapped)
 const prefix = encryption.previewWrittenEncryptedBackupPrefix(wrapped.slice(0, 4096), exportedAt)
 assert.equal(prefix.preview.exportedAt, exportedAt)
 assert.ok(decoded.startsWith(prefix.envelopePrefix))
 assert.equal(encryption.previewWrittenEncryptedBackupPrefix(wrapped.slice(0, 4096), exportedAt + 1), undefined)
 assert.equal(Buffer.from((await service.decrypt(decoded, passphrase)).plaintext).toString('utf8'), payload)
 assert.equal(gunzipSync(decryptedCompressedBytes()).toString(), payload)
 await assert.rejects(service.decrypt(decoded, 'wrong password'), /backup_decrypt_failed/)

 const legacy = JSON.parse(decoded)
 legacy.envelopeVersion = 1
 legacy.aad = encryption.backupEncryptedAad(4)
 const b64 = value => Buffer.from(value, 'base64url')
 const key = await service.deriveKey(passphrase, b64(legacy.kdf.salt), legacy.kdf.iterations)
 const protectedText = Buffer.from(await service.encryptBytes(key, b64(legacy.nonce),
  Buffer.from(encryption.canonicalBackupJson(legacy.aad)), Buffer.from(payload)))
 legacy.payload = protectedText.subarray(0, -16).toString('base64url')
 legacy.tag = protectedText.subarray(-16).toString('base64url')
 const restored = await format.decodeBackupFile(exactBytes(Buffer.from(JSON.stringify(legacy))))
 assert.equal(Buffer.from((await service.decrypt(restored, passphrase)).plaintext).toString('utf8'), payload)

 const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-backup-envelope-preview-'))
 t.after(() => fs.rmSync(directory, { recursive: true, force: true }))
 const file = path.join(directory, 'backup')
 for (const [bytes, original] of [[Buffer.from(wrapped), decoded], [Buffer.from(restored), restored]]) {
  fs.writeFileSync(file, bytes)
  const { payload: projected } = await format.readBackupFileText(file, backupPreviewReader().projectBackupPreviewJson)
  assert.ok(projected.json.length < 1024)
  const previewEnvelope = await backupDoc.parseBackupDocumentJson(projected.json, false, true)
  assert.deepEqual(encryption.encryptedBackupPublicPreview(previewEnvelope), encryption.previewEncryptedBackupEnvelope(original))
  const fullFile = await format.readBackupRestorePayload(file)
  assert.equal(Buffer.from((await service.decrypt(fullFile.payload, passphrase)).plaintext).toString('utf8'), payload)
 }
})

test('new encrypted backups contain saved credentials and plaintext outputs never open the credential stores', async t => {
 const root = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-indexed-credentials-'))
 t.after(() => fs.rmSync(root, { recursive: true, force: true }))
 const filename = path.join(root, 'snapshot.komabk')
 const fixture = backupEncryptionFixture()
 const indexed = indexedBackupFixture(fixture)
 const credentials = {
  translation: { llmSources: [{ apiKey: 'fixture-llm-key', codexTokens: 'fixture-codex-token' }],
   toriiApiKey: 'fixture-torii-key', sidecarPassword: 'fixture-sidecar-password' },
  remoteServers: {},
  webDavConnections: { active: { directory: 'https://fixture.invalid/backup', password: 'fixture-webdav-password' } },
  tracker: { accounts: [{ account: { providerId: 'anilist' }, refreshToken: 'fixture-tracker-refresh' }] },
  sourceCredentials: [
   { sourceId: 'fixture.source', sourceVersion: '1', storageIdentity: 'persisted identity', webToken: false, value: 'fixture-source-private' },
   { sourceId: 'fixture.source', sourceVersion: '1', storageIdentity: 'persisted identity', webToken: true, value: 'fixture-source-token' },
  ],
  sourceWebSessions: [{ sourceId: 'fixture.source', cookie: 'session=fixture-source-cookie' }],
 }
 let reads = 0, sourceReadFails = false
 const read = key => { reads++; return credentials[key] }
 // Use real saved configurations. Type-only legacy fixtures now require
 // reauthentication, including when an encrypted export reads the login.
 const remotePreferences = new Map()
 const remoteAssets = new Map()
 const tags = ['ALIAS', 'SECRET', 'GROUP_ID', 'DATA_LABEL_CRITICAL_1', 'DATA_LABEL_CRITICAL_2', 'RETURN_TYPE', 'RETURN_LIMIT']
 const runtime = require('./remote_server_fixture.cjs')
 const { RemoteServerStore } = runtime.serverRuntime({
  appMembership: { hasProAccess: () => true },
  asset: { Tag: Object.fromEntries(tags.map(tag => [tag, tag])), ReturnType: { ALL: 1 },
   async query(query) {
    const secret = remoteAssets.get(Buffer.from(query.get('ALIAS')).toString())
    return secret === undefined ? [] : [new Map([['SECRET', secret]])]
   } },
 })
 RemoteServerStore.prototype.preferences = async () => ({
  async get(key, fallback) { reads++; return remotePreferences.get(key) ?? fallback },
  async has(key) { return remotePreferences.has(key) },
  async put(key, value) { remotePreferences.set(key, value) },
  async delete(key) { remotePreferences.delete(key) },
  async flush() {},
 })
 const seed = new RemoteServerStore({ filesDir: root })
 seed.writeCredentialAsset = async (kind, ref, value) => {
  remoteAssets.set(`koma.remote-server.${kind}.${ref}`, Uint8Array.from(Buffer.from(value)))
 }
 const basic = { username: 'fixture', password: 'fixture-webdav-password' }
 const fromDevice = {
  komga: await seed.saveKomga({ ...basic, baseUrl: 'https://komga.fixture.invalid', authKind: 'basic' }),
  kavita: await seed.saveKavita({ baseUrl: 'https://kavita.fixture.invalid', apiKey: 'fixture-kavita-key' }),
  webdav: await seed.saveWebDav({ ...basic, baseUrl: 'https://webdav.fixture.invalid' }),
  opds: await seed.saveOpds({ ...basic, rootUrl: 'https://opds.fixture.invalid' }),
 }
 for (const [alias, bytes] of remoteAssets) {
  for (const kind of ['opds', 'webdav']) {
   if (!alias.startsWith('koma.remote-server.' + kind + '.')) continue
   remotePreferences.set(kind + '.credential', Buffer.from(bytes).toString())
   remoteAssets.delete(alias)
  }
 }
 credentials.remoteServers = JSON.parse(JSON.stringify(fromDevice))
 reads = 0
 const { exportBackupSensitiveData } = evaluate('BackupSensitiveData', name => ({
  '../readerTranslation/KomaTranslationSettings': { KomaTranslationSettings: { load: () => read('translation') } },
  './RemoteServerStore': { RemoteServerStore },
  '../deviceSync/DeviceSyncRuntime': { appDeviceSync: { exportBackupCredentials: () => read('webDavConnections') } },
  './TrackerModels': { TrackerPreferencesStore: class { exportBackupCredentials() { return read('tracker') } } },
  '../sourceRuntime/SourceRuntimeAppRegistry': { appSourceRuntimeRegistry: { list: () => [
   { importStatus: 'imported', sourceId: 'fixture.source', manifestVersion: '1', authentication: { webToken: {} } },
   { importStatus: 'catalog', sourceId: 'available.only', manifestVersion: '1' },
  ] } },
  '../sourceRuntime/SourcePrivateSessionHost': { SourcePrivateSessionHost: { readBackupValue: (sourceId, identity, web) => {
   if (sourceReadFails) throw new Error('fixture-forbidden-secret')
   assert.equal(sourceId, 'fixture.source')
   assert.equal(identity, 'persisted identity')
   return read('sourceCredentials')[Number(web)].value
  } } },
  '../sourceRuntime/SourceWebSessionStore': { sourceSessionStorageIdentity: () => 'persisted identity',
   appSourceWebSessionStore: { exportBackupSessions: () => read('sourceWebSessions') } },
 })[name])
 const src = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/model/BackupService.ets'), 'utf8')
 const between = (start, end) => src.slice(src.indexOf(start), src.indexOf(end, src.indexOf(start)))
 const methods = between('  async export(content?', '  async loadAutomaticPreferences(') +
  between('  async exportToPicker(', '  async exportLocalCopyToPicker(') +
  between('  async exportEncryptedToPicker(', '  async importFromPicker(')
 const js = ts.transpileModule('class BackupExport { ' + methods + ' }', {
  compilerOptions: { target: ts.ScriptTarget.ES2020 },
 }).outputText
 let deniedWrite = false
 let writeCheckFailure
 const exportsByPort = {
  BACKUP_SCHEMA_VERSION: 3, BACKUP_ENCRYPTED_SCHEMA_VERSION: 4, BACKUP_PASSPHRASE_MIN_LENGTH: 8,
  BACKUP_FILE_EXTENSION: '.komabk', formatBackupExportedAt: String, ensureLocalBackupDirectory: async () => path.dirname(filename),
  checkLocalBackupDirectoryWritable: load({ access: async (target, mode) => {
   if (mode !== undefined && writeCheckFailure) throw writeCheckFailure
   if (mode !== undefined && deniedWrite) return false
   return fs.existsSync(target)
  } }).checkLocalBackupDirectoryWritable,
  exportBackupSensitiveData, BackupRestoreActivity: { runWrite: action => action() }, DiagnosticLogger: { info() {} },
 }
 const BackupExport = new Function(...Object.keys(exportsByPort), js + '\nreturn BackupExport')(...Object.values(exportsByPort))
 const instance = new BackupExport()
 const outputs = []
 const passphrase = 'test-only passphrase 2026'
 instance.context = { filesDir: 'fixture' }
 instance.buildBackupMetadata = async schemaVersion => ({ schemaVersion, exportedAt: 100,
  libraryStore: '{"comics":[]}', readingProgress: '{"progress":[]}' })
 instance.exportFromSnapshot = async (document, password, plainJson) => plainJson ? JSON.stringify(document) :
  indexed.writeIndexedBackup(document, document.exportedAt, password)
 instance.writeLocalBackup = async (_name, bytes) => { outputs.push(bytes) }
 instance.saveBackupToPicker = async bytes => { outputs.push(bytes); return 'fixture-uri' }
 deniedWrite = true
 await assert.rejects(instance.exportLocal(), /backup_local_directory_not_writable/)
 assert.equal(outputs.length, 0)
 deniedWrite = false
 // The system returned an error instead of false on 197. Preserve the code
 // and the same safe reason in a scheduled job; don't label every IO failure.
 const { automaticBackupFailureCode } = load()
 writeCheckFailure = Object.assign(new Error('Permission denied'), { code: 13900012 })
 await assert.rejects(instance.exportEncryptedLocal(passphrase), error =>
  error.code === 13900012 && automaticBackupFailureCode(error.message) === 'backup_local_directory_not_writable')
 writeCheckFailure = Object.assign(new Error('IO error at private path'), { code: 13900005 })
 await assert.rejects(instance.exportLocal(), error =>
  error === writeCheckFailure && automaticBackupFailureCode(error.message) === 'backup_auto_export_failed')
 assert.equal(outputs.length, 0)
 writeCheckFailure = undefined
 await instance.exportLocal()
 await instance.exportToPicker()
 for (const bytes of outputs.splice(0)) {
  assert.equal(format.isIndexedBackupFile(bytes), true)
  assert.equal(format.readBackupFileHeader(bytes).encrypted, false)
  fs.writeFileSync(filename, Buffer.from(bytes))
  const selection = await indexed.readIndexedBackupReference(filename)
  const payload = await indexed.readIndexedBackupDocument(selection)
  assert.equal((await backupDoc.parseBackupDocumentJson(payload)).sensitiveData, undefined)
 }
 assert.equal(JSON.parse(await instance.exportBackgroundTemplate()).sensitiveData, undefined)
 assert.equal(JSON.parse(await instance.export()).sensitiveData, undefined)
 await assert.rejects(instance.exportEncryptedLocal('short'), /backup_passphrase_too_short/)
 assert.equal(reads, 0)
 await instance.exportEncryptedLocal(passphrase)
 await instance.exportEncryptedToPicker(passphrase)
 for (const bytes of outputs.splice(0)) {
  const outer = Buffer.from(bytes).toString('utf8')
  assert.equal(format.readBackupFileHeader(bytes).encrypted, true)
  assert.doesNotMatch(outer, /sensitiveData|fixture-(?:llm|tracker|webdav|source)|test-only passphrase/)
  fs.writeFileSync(filename, Buffer.from(bytes))
  const reference = await indexed.readIndexedBackupReference(filename)
  await assert.rejects(indexed.readIndexedBackupPreview(reference, 'wrong passphrase'), /backup_decrypt_failed/)
  const opened = await indexed.readIndexedBackupPreview(reference, passphrase)
  const decoded = await backupDoc.parseBackupDocumentJson(await indexed.readIndexedBackupDocument(opened.reference))
  assert.deepEqual(decoded.sensitiveData, { schemaVersion: 1, ...credentials })
 }
 sourceReadFails = true
 await assert.rejects(instance.exportEncryptedLocal(passphrase), { message: 'backup_sensitive_data_unavailable' })
 assert.equal(outputs.length, 0)
})

test('cover-only plain and encrypted files expose matching IDs without library rows or local paths', async t => {
 const root = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-cover-selection-'))
 t.after(() => fs.rmSync(root, { recursive: true, force: true }))
 const filename = path.join(root, 'selection.komabk')
 const indexed = indexedBackupFixture()
 const { projectBackup } = evaluate('BackupSelection', () => ({}))
 for (const password of [undefined, 'temporary cover fixture']) {
  const doc = { schemaVersion: 5, parts: ['covers'], exportedAt: 100, readingProgress: '{"progress":[]}',
   customCovers: [{ comicId: 'work', base64: 'YQ==' }] }
  projectBackup(doc, { schemaVersion: 1, comics: [{ id: 'work', title: 'private', personalNotes: 'note', customCoverUri: 'file://original' }] })
  fs.writeFileSync(filename, Buffer.from(await indexed.writeIndexedBackup(doc, 100, password)))
  const opened = await indexed.readIndexedBackupPreview(await indexed.readIndexedBackupReference(filename), password)
  assert.deepEqual(opened.details.personalIds, ['work'])
  assert.deepEqual(opened.details.preview.parts, ['covers'])
  assert.equal(opened.details.preview.libraryItemCount, 0)
  const restored = await backupDoc.parseBackupDocumentJson(await indexed.readIndexedBackupDocument(opened.reference))
  assert.deepEqual(restored.personalItems, [{ id: 'work', customCoverUri: 'attachment' }])
  assert.deepEqual(restored.customCovers, doc.customCovers)
  assert.doesNotMatch(JSON.stringify(restored), /private|original|personalNotes/)
 }
})

test('indexed preview reads only its small section and restore detects a changed attachment', async t => {
 const root = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-indexed-preview-'))
 t.after(() => fs.rmSync(root, { recursive: true, force: true }))
 const filename = path.join(root, 'snapshot.komabk')
 let totalRead = 0
 const boundedEncoder = evaluate('BackupDocumentJson', () => {}, {
  parse: JSON.parse,
  stringify(value) {
   const result = JSON.stringify(value)
   if (result?.length > 64 * 1024) throw new Error('fixture shared heap allocation failed')
   return result
  },
 })
 const indexed = indexedBackupFixture(backupEncryptionFixture(), async (fd, bytes) => {
  const count = await fileIoBytes.read(fd, bytes)
  totalRead += count
  return count
 }, boundedEncoder)
 const snapshot = { schemaVersion: 3, exportedAt: 100, libraryStore: '{"comics":[{"id":"作品"}]}',
  readingProgress: '{"progress":[{"comicId":"作品"}]}',
  sourcePackages: [{ bytes: crypto.randomBytes(4 * 1024 * 1024).toString('base64'),
   icon: { description: '字'.repeat(4095) + '🧭\n"' + '\\'.repeat(70_000) } }],
  customCovers: [{ bytes: 'cover bytes' }] }
 for (const passphrase of [undefined, 'temporary indexed fixture']) {
  const bytes = Buffer.from(await indexed.writeIndexedBackup(snapshot, 100, passphrase))
  fs.writeFileSync(filename, bytes)
  totalRead = 0
  const reference = await indexed.readIndexedBackupReference(filename)
  const opened = await indexed.readIndexedBackupPreview(reference, passphrase)
  assert.ok(bytes.length > 4 * 1024 * 1024)
  assert.ok(totalRead < 4096, `preview read ${totalRead} bytes`)
  assert.equal(opened.details.preview.sourcePackageCount, 1)
  assert.equal(opened.details.preview.progressCount, 1)
  assert.deepEqual(await backupDoc.parseBackupDocumentJson(await indexed.readIndexedBackupDocument(opened.reference)), snapshot)
  const attachments = new BackupRestoreAttachments(root)
  const restored = await backupDoc.parseBackupDocumentJson(await indexed.readIndexedBackupDocument(opened.reference, attachments))
  assert.deepEqual(restored, { ...snapshot, sourcePackages: [], customCovers: [] })
  assert.deepEqual(await attachments.items('sourcePackages').read(0), snapshot.sourcePackages[0])
  assert.deepEqual(await attachments.items('customCovers').read(0), snapshot.customCovers[0])
  await attachments.discard()
  bytes[bytes.length - 1] ^= 1
  fs.writeFileSync(filename, bytes)
  const changed = new BackupRestoreAttachments(root)
  try {
   await assert.rejects(indexed.readIndexedBackupDocument(opened.reference, changed), /backup_(content_invalid|decrypt_failed|invalid_gzip)|incorrect length/)
  } finally {
   await changed.discard()
  }
  assert.deepEqual(fs.readdirSync(path.join(root, 'backup-restore-attachments')), [])
 }
})

test('indexed restore accepts the valid empty attachment member written by older devices', async t => {
 const root = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-empty-backup-attachments-'))
 t.after(() => fs.rmSync(root, { recursive: true, force: true }))
 const filename = path.join(root, 'snapshot.komabk')
 const indexed = indexedBackupFixture(backupEncryptionFixture())
 const snapshot = { schemaVersion: 3, exportedAt: 100, libraryStore: '{"comics":[{"id":"work"}]}',
  readingProgress: '{"progress":[{"comicId":"work","pageIndex":1}]}' }
 const emptyFields = { sourcePackages: [], customCovers: [], enhancedCovers: [] }
 const bytes = Buffer.from(await indexed.writeIndexedBackup({ ...snapshot, ...emptyFields }, 100))
 const attachmentIndex = 56 + 2 * 36
 const attachmentStart = bytes.length - bytes.readUInt32BE(attachmentIndex)
 assert.deepEqual(JSON.parse(gunzipSync(bytes.subarray(attachmentStart)).toString()), {})
 const oldAttachment = Buffer.from('1f8b080000000000000303000000000000000000', 'hex')
 const old = Buffer.concat([bytes.subarray(0, attachmentStart), oldAttachment])
 old.writeUInt32BE(oldAttachment.length, attachmentIndex)
 crypto.createHash('sha256').update(oldAttachment).digest().copy(old, attachmentIndex + 4)
 fs.writeFileSync(filename, old)
 const reference = await indexed.readIndexedBackupReference(filename)
 const attachments = new BackupRestoreAttachments(root)
 assert.deepEqual(await backupDoc.parseBackupDocumentJson(await indexed.readIndexedBackupDocument(reference, attachments)), snapshot)
 assert.deepEqual(await backupDoc.parseBackupDocumentJson(await indexed.readIndexedBackupDocument(reference)), snapshot)
 const damaged = Buffer.from(old)
 damaged[damaged.length - 8] ^= 1
 fs.writeFileSync(filename, damaged)
 await assert.rejects(indexed.readIndexedBackupDocument(reference, attachments), /backup_content_invalid/)
})

test('ordinary auto-backup restore keeps large legacy source and cover records on disk one at a time', async t => {
 const root = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-ordinary-auto-restore-'))
 t.after(() => fs.rmSync(root, { recursive: true, force: true }))
 const filename = path.join(root, 'auto.komabk')
 const packages = Array.from({ length: 11 }, (_, i) => ({ sourceId: `fixture-${i}`, wasmBase64: crypto.randomBytes(4 * 1024 * 1024).toString('base64') }))
 const cover = { comicId: '作品', base64: 'fixture-cover' }
 const snapshot = { schemaVersion: 3, sourcePackages: packages, customCovers: [cover],
  libraryStore: '{"comics":[{"id":"作品"}]}', readingProgress: '{"progress":[]}' }
 await fs.promises.writeFile(filename, Buffer.from(await format.encodeBackupFile(JSON.stringify(snapshot),
  { exportedAt: 150, encrypted: false })))
 assert.ok(fs.statSync(filename).size > 42 * 1024 * 1024)
 const attachments = new BackupRestoreAttachments(root)
 const scanner = backupPreviewReader()
 const preview = await format.readBackupFileText(filename, next => scanner.projectBackupPreviewJson(next), 1024 * 1024)
 const result = await format.readBackupFileText(filename, next => scanner.readBackupRestoreJson(next, attachments), 1024 * 1024)
 assert.equal(result.fingerprint, preview.fingerprint)
 assert.deepEqual(await backupDoc.parseBackupDocumentJson(result.payload), { ...snapshot, sourcePackages: [], customCovers: [] })
 const items = attachments.items('sourcePackages')
 assert.equal(items.count, packages.length)
 for (let index = 0; index < items.count; index++) assert.deepEqual(await items.read(index), packages[index])
 assert.deepEqual(await attachments.items('customCovers').read(0), cover)
 await attachments.discard()
 const interrupted = new BackupRestoreAttachments(root)
 await interrupted.write('sourcePackages', [JSON.stringify(packages[0])])
 await BackupRestoreAttachments.discardInterrupted(root)
 assert.deepEqual(fs.readdirSync(root), ['auto.komabk'])
})

test('background app-managed backup writes an encrypted file and fails closed when the passphrase cannot be read', async t => {
 const root = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-backup-background-')); t.after(() => fs.rmSync(root, { recursive: true, force: true }))
 const priv = path.join(root, 'private'), pub = path.join(root, 'public'); fs.mkdirSync(path.join(priv, 'backups'), { recursive: true }); fs.mkdirSync(pub)
 fs.writeFileSync(path.join(priv, 'backups', 'old.json'), 'legacy')
 fs.writeFileSync(path.join(priv, 'config.json'), JSON.stringify({ backup: { enabled: true, backgroundEnabled: true, lastRunAt: 0, intervalHours: 24, directoryUri: '', retentionCount: 5 } }))
 fs.writeFileSync(path.join(priv, 'snapshot.json'), JSON.stringify({ schemaVersion: 3,
  libraryStore: '{"comics":[]}', readingProgress: '{"progress":[]}' }))
 const progress = '{"progress":[{"comicId":"work","pageIndex":3}]}'
 const indexed = indexedBackupFixture()
 const passphrase = 'backup fixture passphrase'
 let configuredPassphrase
 let secureStoreUnavailable = false
 let cloudCopyUnavailable = false
 let proExpiresAt = 0
 const externalBackups = []
 const fileIo = { accessSync: fs.existsSync, readTextSync: p => fs.readFileSync(p, 'utf8'), access: async p => fs.existsSync(p),
  readText: p => fs.promises.readFile(p, 'utf8'), mkdir: async (p, recursive) => fs.promises.mkdir(p, { recursive }), listFile: p => fs.promises.readdir(p), unlink: p => fs.promises.unlink(p),
  rename: fs.promises.rename, stat: fs.promises.stat,
  async copyFile(source, target) {
   await fs.promises.copyFile(source, target)
   if (cloudCopyUnavailable) throw Error('cloud mount stopped during the copy')
  } }
 const cloud = path.join(root, 'cloud'); fs.mkdirSync(cloud)
 const cloudStorage = evaluate('BackupCloudStorage', name => ({
  '@kit.ArkTS': arkTS, '@kit.CoreFileKit': { fileIo }, './BackupFileFormat': format,
  '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { exception() {} } },
 })[name])
 const deps = {
  '@kit.AbilityKit': { appManager: { getRunningProcessInformation: async () => [], ProcessState: {} } },
  '@kit.CoreFileKit': { fileIo }, './ComicCoverBackupExport': { exportComicCovers: async () => [] },
  '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { info() {}, warn() {}, exception() {} } }, './LibraryStore': { InMemoryLibraryStore: class {} },
  './LibraryPersistence': { prepareLiveLibraryStorage: async () => {} },
  './BusinessBackupExport': { exportLibraryBackup: () => '{"comics":[]}', exportReaderBackup: () => progress },
  './ReaderSessionStore': { prepareLiveReaderStorage: async () => {}, readLiveReaderSnapshot: () => progress },
  './OfflineDownloadQueueStore': { readableOfflineDownloadQueuePath: () => path.join(priv, 'queue.json'),
    offlineDownloadQueuePath: () => path.join(priv, 'queue.json'),
    prepareOfflineQueueDatabase: async () => {}, usesOfflineQueueDatabase: () => false,
  },
  './KomaContentStorage': { komaContentStorageBase: () => pub }, './BackupLocalStorage': load(),
  '../common/Constants': { KOMA_BUNDLE_NAME: 'com.honjow.koma' }, './AutomationStateEpoch': { automationEpoch: () => ({ restoring: false, generation: 1 }), currentAutomationEpoch: () => true },
  './BackupAutomaticDirectory': { async writeAutomaticBackupToDirectory(uri, payload) {
   assert.equal(uri, 'fixture-local-folder')
   const destination = path.join(root, 'external-' + externalBackups.length + '.komabk')
   await format.publishBackupFile(destination, payload)
   externalBackups.push(destination)
   return destination
  } },
  './BackupCloudStorage': cloudStorage,
  '../membership/MembershipService': { MembershipService: { backgroundProExpiry: async () => proExpiresAt } },
  '../membership/MembershipAccess': evaluate('../membership/MembershipAccess', () => ({})),
  './BackupFileFormat': format, './BackupIndexedFile': indexed,
  './BackupAutomaticEncryption': { async readAutomaticBackupPassphrase() {
   if (secureStoreUnavailable) throw new Error('backup_auto_passphrase_unavailable')
   return configuredPassphrase
  } },
  './BackupEncryptionService': { BACKUP_ENCRYPTED_CONTENT_SCHEMA_VERSION: 4 },
  './BackupSensitiveData': { exportBackupSensitiveData: async () => ({ testToken: 'encrypted-fixture-token' }) },
  './AppFileTextPersistence': { writeAppTextFile: (p, value) => fs.writeFileSync(p, value) },
  './RemoteServerStore': { RemoteServerStore: class {
   async exportSuwayomiIdentities() { return [{ kind: 'suwayomi', id: 'suwayomi-unused', endpointKey: 'a'.repeat(64) }] }
  } },
  '../sourceRuntime/SourceRuntimeAppRegistry': { exportInstalledSourcePackages: () => [] },
  './LocalLibraryMetadataService': { exportLocalLibraryMetadataBackupEntries: () => [] },
  './BackgroundMaintenanceContract': { BACKUP_BACKGROUND_WORK_ID: 7102, MAINTENANCE_CONFIG_FILE: 'config.json', BACKUP_SNAPSHOT: 'snapshot.json', BACKUP_BACKGROUND_RESULT: 'result.json' },
 }
 deps['./BackupSelection'] = evaluate('BackupSelection', () => ({}))
 Object.assign(deps, {
  '@kit.ArkData': { relationalStore: {TransactionType:{DEFERRED:0}} },
  './UserDataDatabase': { openUserDataSnapshotDatabase: async () => ({
   createTransaction: async () => ({rollback:async()=>{}}), close:async()=>{} }) },
  './LibraryRdbStorage': {LibraryRdbStorage:class { migrated(){return false} }},
  './ReaderRdbStorage': {ReaderRdbStorage:class { migrated(){return false} }},
  '../sourceRuntime/SourceRegistryDatabase': {readSourceRegistrySnapshot:()=>undefined},
 })
 deps['./LibraryPersistence'].libraryStoreBackupPayload = v => v
 deps['./ReaderSessionStore'].normalizeReaderSessionBackupPayload = v => v
 deps['./BusinessBackupExport'].exportFootprints = () => []
 deps['./BackupBusinessSnapshot'] = evaluate('BackupBusinessSnapshot', name => deps[name] || {})
 const exports = evaluate('BackgroundMaintenanceWorker', name => deps[name] || {})
 await exports.executeBackgroundMaintenance({ filesDir: priv }, 7102, {}, () => false)
 const defaultName = fs.readdirSync(path.join(pub, 'backups')).find(name => name.startsWith('koma-backup-'))
 assert.equal((await indexed.readIndexedBackupReference(path.join(pub, 'backups', defaultName))).header.encrypted, false)
 fs.unlinkSync(path.join(priv, 'result.json'))
 configuredPassphrase = passphrase
 await exports.executeBackgroundMaintenance({ filesDir: priv }, 7102, {}, () => false)
 const names = fs.readdirSync(path.join(pub, 'backups'))
 assert.ok(names.includes('old.json')); const generated = names.find(name => name.startsWith('koma-auto-'))
 assert.ok(generated.endsWith('.komabk'))
 const reference = await indexed.readIndexedBackupReference(path.join(pub, 'backups', generated))
 assert.equal(reference.header.encrypted, true)
 const { reference: opened } = await indexed.readIndexedBackupPreview(reference, passphrase)
 const payload = await indexed.readIndexedBackupDocument(opened)
 const restored = await backupDoc.parseBackupDocumentJson(payload)
 assert.equal(restored.readingProgress, progress)
 assert.equal(restored.sensitiveData.testToken, 'encrypted-fixture-token')
 assert(!fs.readFileSync(path.join(priv, 'snapshot.json'), 'utf8').includes('encrypted-fixture-token'))
 assert.deepEqual(fs.readdirSync(path.join(priv, 'backups')), [])
 fs.unlinkSync(path.join(priv, 'result.json'))
 const packages = deps['../sourceRuntime/SourceRuntimeAppRegistry']
 const exportPackages = packages.exportInstalledSourcePackages
 packages.exportInstalledSourcePackages = () => { throw new Error('package unavailable') }
 await assert.rejects(exports.executeBackgroundMaintenance({ filesDir: priv }, 7102, {}, () => false), /package unavailable/)
 const failedExport = JSON.parse(fs.readFileSync(path.join(priv, 'result.json'), 'utf8'))
 assert.equal(failedExport.failureCode, 'backup_auto_export_failed')
 assert.equal(failedExport.lastRunAt, 0)
 assert.deepEqual(fs.readdirSync(path.join(pub, 'backups')), names)
 packages.exportInstalledSourcePackages = exportPackages
 secureStoreUnavailable = true
 await assert.rejects(exports.executeBackgroundMaintenance({ filesDir: priv }, 7102, {}, () => false), /backup_auto_passphrase_unavailable/)
 assert.deepEqual(fs.readdirSync(path.join(pub, 'backups')), names)

 secureStoreUnavailable = false
 const configPath = path.join(priv, 'config.json')
 const config = JSON.parse(fs.readFileSync(configPath, 'utf8'))
 config.backup.directoryUri = 'fixture-local-folder'
 config.backup.cloudEnabled = true
 fs.writeFileSync(configPath, JSON.stringify(config))
 const context = { filesDir: priv, cloudFileDir: cloud }
 await exports.executeBackgroundMaintenance(context, 7102, {}, () => false)
 const [record] = await cloudStorage.listCloudBackups(context)
 assert.equal(record.encrypted, true)
 assert.equal(record.uploaded, false)
 const cloudPath = cloudStorage.cloudBackupPath(context, record.fileName)
 assert.equal(externalBackups.length, 1)
 assert.deepEqual(fs.readFileSync(cloudPath), fs.readFileSync(externalBackups[0]))
 const cloudPreview = await indexed.readIndexedBackupPreview(await indexed.readIndexedBackupReference(cloudPath), passphrase)
 assert.equal((await backupDoc.parseBackupDocumentJson(await indexed.readIndexedBackupDocument(cloudPreview.reference))).readingProgress,
  progress)

 fs.unlinkSync(path.join(priv, 'result.json'))
 cloudCopyUnavailable = true
 await exports.executeBackgroundMaintenance(context, 7102, {}, () => false)
 const outcome = JSON.parse(fs.readFileSync(path.join(priv, 'result.json'), 'utf8'))
 assert.equal(outcome.failureCode, 'backup_auto_cloud_copy_failed')
 assert.ok(outcome.lastRunAt > 0)
 assert.deepEqual(fs.readdirSync(path.dirname(cloudPath)), [record.fileName])
 assert.equal(externalBackups.length, 2)

 fs.unlinkSync(path.join(priv, 'result.json'))
 proExpiresAt = Date.now() - 10
 cloudCopyUnavailable = false
 await exports.executeBackgroundMaintenance(context, 7102, {}, () => false)
 assert.equal(externalBackups.length, 3, 'expired entitlement must still write the ordinary local backup')
 assert.deepEqual(await cloudStorage.listCloudBackups(context), [record], 'old cloud backup remains available')
 assert.equal(JSON.parse(fs.readFileSync(path.join(priv, 'result.json'), 'utf8')).failureCode, '')
 fs.unlinkSync(path.join(priv, 'result.json'))
 fs.writeFileSync(path.join(priv, 'snapshot.json'), JSON.stringify({ schemaVersion: 5, parts: ['notes'],
  libraryStore: '{"comics":[]}', readingProgress: '{"progress":[]}' }))
 deps['./BusinessBackupExport'].exportLibraryBackup = () => JSON.stringify({ schemaVersion: 1,
  comics: [{ id: 'work', title: 'excluded', personalNotes: 'selected' }] })
 deps['./BusinessBackupExport'].exportReaderBackup = () => assert.fail('notes must not read progress')
 packages.exportInstalledSourcePackages = () => assert.fail('notes must not read packages')
 deps['./BackupSensitiveData'].exportBackupSensitiveData = () => assert.fail('notes must not read credentials')
 await exports.executeBackgroundMaintenance(context, 7102, {}, () => false)
 const selected = await indexed.readIndexedBackupPreview(await indexed.readIndexedBackupReference(externalBackups[3]), passphrase)
 const data = await backupDoc.parseBackupDocumentJson(await indexed.readIndexedBackupDocument(selected.reference))
 assert.deepEqual(data.parts, ['notes'])
 assert.deepEqual(data.personalItems, [{ id: 'work', personalNotes: 'selected' }])
 assert.equal(data.suwayomiIdentities, undefined, 'a local note has no server identity')
 assert.deepEqual(JSON.parse(data.libraryStore).comics, [])
 assert.equal(data.sensitiveData, undefined)
})

test('automatic encryption configuration rotates one local Asset and distinguishes missing data from access failure', async () => {
 const Tags = { ALIAS: 1, SECRET: 2, RETURN_TYPE: 3, ACCESSIBILITY: 4, CONFLICT_RESOLUTION: 5 }
 let stored
 let failure
 const api = { Tag: Tags, ReturnType: { ALL: 1 }, Accessibility: { DEVICE_FIRST_UNLOCKED: 2 },
  ConflictResolution: { OVERWRITE: 1 },
  async query() {
   if (failure) throw Object.assign(Error('fixture'), { code: failure })
   if (!stored) throw Object.assign(Error('fixture'), { code: 24000002 })
   return [stored]
  },
  async add(values) { assert.equal(values.get(Tags.ACCESSIBILITY), 2); stored = new Map(values) },
  async remove() { stored = undefined },
 }
 const { readAutomaticBackupPassphrase, saveAutomaticBackupPassphrase } = evaluate('BackupAutomaticEncryption', name => ({
  '@kit.AssetStoreKit': { asset: api }, '@kit.ArkTS': arkTS,
  './BackupEncryptionService': { BACKUP_PASSPHRASE_MIN_LENGTH: 8 },
 })[name])
 assert.equal(await readAutomaticBackupPassphrase(), undefined)
 await saveAutomaticBackupPassphrase('第一次設定測試口令 😺')
 assert.equal(await readAutomaticBackupPassphrase(), '第一次設定測試口令 😺')
 await saveAutomaticBackupPassphrase('新口令 fixture')
 failure = 24000001
 await assert.rejects(readAutomaticBackupPassphrase(), /backup_auto_passphrase_unavailable/)
 failure = undefined
 assert.equal(await readAutomaticBackupPassphrase(), '新口令 fixture')
 await saveAutomaticBackupPassphrase()
 assert.equal(await readAutomaticBackupPassphrase(), undefined)
})
test('automatic directory selection releases only newly acquired grants when a later grant fails', async () => {
 for (const initial of [0, 1]) {
  let grants = initial
  const revoked = []
  const fileShare = { OperationMode: { READ_MODE: 1, WRITE_MODE: 2 },
   checkPersistentPermission: async policies => policies.map(policy => (grants & policy.operationMode) !== 0),
   persistPermission: async ([policy]) => {
    if (policy.operationMode === 2) throw new Error('write grant failed')
    grants |= policy.operationMode
   },
   revokePermission: async ([policy]) => { revoked.push(policy.operationMode); grants &= ~policy.operationMode },
  }
  const automatic = evaluate('BackupAutomaticDirectory', name => ({
  './KomaContentStorage': { komaContentStorageUri: () => 'file://docs/storage/Users/currentUser/Download/com.honjow.koma' },
   '@kit.CoreFileKit': { fileIo: {}, fileShare, fileUri: {}, picker: {
    DocumentViewPicker: class { async select() { return ['directory-uri'] } },
    DocumentSelectMode: { FOLDER: 1 },
   } },
   './BackupFileFormat': format,
   '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn() {}, info() {} } },
  })[name])
  await assert.rejects(automatic.selectAutomaticBackupDirectory({}), /write grant failed/)
  assert.equal(grants, initial)
  assert.deepEqual(revoked, initial === 0 ? [1] : [])
 }
})
test('automatic directory selection keeps successful grants and releases new ones if activation fails', async () => {
 for (const failed of [false, true]) {
  let grants = 1
  const revoked = []
  const fileShare = { OperationMode: { READ_MODE: 1, WRITE_MODE: 2 },
   checkPersistentPermission: async policies => policies.map(policy => (grants & policy.operationMode) !== 0),
   persistPermission: async ([policy]) => { grants |= policy.operationMode },
   revokePermission: async ([policy]) => { revoked.push(policy.operationMode); grants &= ~policy.operationMode },
   activatePermission: async () => { if (failed) throw new Error('activate failed') },
  }
  const automatic = evaluate('BackupAutomaticDirectory', name => ({
  './KomaContentStorage': { komaContentStorageUri: () => 'file://docs/storage/Users/currentUser/Download/com.honjow.koma' },
   '@kit.CoreFileKit': { fileIo: { access: async () => { throw new Error('probe failed') } }, fileShare,
    fileUri: { FileUri: class { constructor(uri) { this.path = uri } } }, picker: {
     DocumentViewPicker: class { async select() { return ['directory-uri'] } },
     DocumentSelectMode: { FOLDER: 1 },
    } },
   './BackupFileFormat': format,
   '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn() {}, info() {} } },
  })[name])
  if (failed) {
   await assert.rejects(automatic.selectAutomaticBackupDirectory({}), /backup_directory_permission_revoked/)
   assert.equal(grants, 1)
   assert.deepEqual(revoked, [2])
  } else {
   assert.deepEqual(await automatic.selectAutomaticBackupDirectory({}), { uri: 'directory-uri', ownedModes: 3 })
   assert.equal(grants, 3)
   assert.deepEqual(revoked, [])
  }
 }
})
test('automatic directory selection releases new grants when permission readback fails', async () => {
 let grants = 0, checks = 0
 const revoked = []
 const fileShare = { OperationMode: { READ_MODE: 1, WRITE_MODE: 2 },
  checkPersistentPermission: async policies => {
   if (++checks === 2) throw new Error('readback failed')
   return policies.map(policy => (grants & policy.operationMode) !== 0)
  },
  persistPermission: async ([policy]) => { grants |= policy.operationMode },
  revokePermission: async ([policy]) => { revoked.push(policy.operationMode); grants &= ~policy.operationMode },
 }
 const automatic = evaluate('BackupAutomaticDirectory', name => ({
  './KomaContentStorage': { komaContentStorageUri: () => 'file://docs/storage/Users/currentUser/Download/com.honjow.koma' },
  '@kit.CoreFileKit': { fileIo: {}, fileShare, fileUri: {}, picker: {
   DocumentViewPicker: class { async select() { return ['directory-uri'] } },
   DocumentSelectMode: { FOLDER: 1 },
  } },
  './BackupFileFormat': format,
  '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn() {}, info() {} } },
 })[name])
 await assert.rejects(automatic.selectAutomaticBackupDirectory({}), /readback failed/)
 assert.equal(grants, 0)
 assert.deepEqual(revoked, [1, 2])
})
test('moving the optional automatic copy keeps write access to the public content root', async () => {
 const contentRoot = 'file://docs/storage/Users/currentUser/Download/com.honjow.koma'
 const external = 'file://docs/storage/Users/currentUser/Documents/Other'
 const grants = new Map([[contentRoot + '/', 3], [external, 3]])
 const fileShare = { OperationMode: { READ_MODE: 1, WRITE_MODE: 2 },
  async revokePermission([policy]) { grants.set(policy.uri, grants.get(policy.uri) & ~policy.operationMode) },
  async checkPersistentPermission(policies) { return policies.map(policy => (grants.get(policy.uri) & policy.operationMode) !== 0) },
 }
 const automatic = evaluate('BackupAutomaticDirectory', name => ({
  '@kit.CoreFileKit': { fileShare }, './BackupFileFormat': format,
  './KomaContentStorage': { komaContentStorageUri: () => contentRoot },
  '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { info() {} } },
 })[name] ?? {})
 const setting = automatic.automaticBackupDirectorySetting(contentRoot + '/')
 assert.ok(setting && !setting.includes(contentRoot))
 assert.equal(automatic.automaticBackupDirectoryUri(setting), contentRoot)
 assert.equal(automatic.automaticBackupDirectoryUri(automatic.automaticBackupDirectorySetting('')), '')
 assert.equal(automatic.automaticBackupDirectoryUri(automatic.automaticBackupDirectorySetting(external)), external)
 await automatic.releaseAutomaticBackupDirectory(contentRoot + '/', 3, [])
 await automatic.releaseAutomaticBackupDirectory(external, 3, [external + '/comics'])
 assert.equal(grants.get(contentRoot + '/'), 3)
 assert.equal(grants.get(external), 1)
})
test('automatic directory retains one mixed-format history and leaves other files alone', async t => {
 const root = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-backup-external-'))
 t.after(() => fs.rmSync(root, { recursive: true, force: true }))
 const directory = path.join(root, 'Koma-Backups')
 fs.mkdirSync(directory)
 const at = 1700000000000
 const oldJson = `koma-auto-${at - 2}-${at - 2}.json`
 const oldCompressed = `koma-auto-${at - 3}-${at - 3}.komabk`
 const unrelated = 'personal.json'
 const plain = '{"readingProgress":"page-37"}'
 const bytes = await format.encodeBackupFile(plain, { exportedAt: at, encrypted: false })
 fs.writeFileSync(path.join(directory, oldJson), plain)
 fs.writeFileSync(path.join(directory, oldCompressed), Buffer.from(bytes))
 fs.writeFileSync(path.join(directory, unrelated), plain)
 const automatic = evaluate('BackupAutomaticDirectory', name => ({
  './KomaContentStorage': { komaContentStorageUri: () => 'file://docs/storage/Users/currentUser/Download/com.honjow.koma' },
  '@kit.CoreFileKit': {
   fileIo: { access: fs.existsSync, mkdir: fs.promises.mkdir, listFile: fs.promises.readdir, unlink: fs.promises.unlink },
   fileShare: { activatePermission: async () => {}, OperationMode: { READ_MODE: 1, WRITE_MODE: 2 } },
   fileUri: { FileUri: class { constructor(uri) { this.path = uri } } },
  },
  './BackupFileFormat': format, './BackupDocumentJson': backupDoc,
  '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { exception(_tag, _event, error) { throw error } } },
 })[name])
 const saved = await automatic.writeAutomaticBackupToDirectory(root, bytes, 2, at)
 assert.ok(saved.endsWith('.komabk'))
 assert.deepEqual(fs.readdirSync(directory).sort(), [oldJson, path.basename(saved), unrelated].sort())
 assert.equal(await format.decodeBackupFile(exactBytes(fs.readFileSync(saved))), plain)
})
test('a previously used public root cannot silently become an empty private backup list', async () => {
 const service = load(); const context = { filesDir: '/private-root', publicBase: '/private-root' }
 await assert.rejects(service.ensureLocalBackupDirectory(context), /backup_public_storage_unavailable/)
})

test('portable AI skeleton and authenticated six-store round trip, partial restore and reverse undo', async t => {
 const { environment, translation, plain } = require('./backup_roundtrip_fixture.cjs')
 const root = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-roundtrip-'))
 t.after(() => fs.rmSync(root, { recursive: true, force: true }))
 const device = () => environment(fs.mkdtempSync(path.join(root,'device-')))
 const src = device()
 const value = translation(src)
 await src.Store.restoreFromBackup(src.context, value)
 const binding = { sourceProfileId: 'connection', sourceRevision: 2, modelId: 'model', reasoningEffort: 'high',
  routeHint: { id: 'model', api: 'chat', textOnly: true } }
 src.ports.TextAiSettings.TextAiSettings.save(src.context, { ...binding, targetLanguage: 'ja', detailTranslateScope: 'synopsis_only' })
 src.ports.ChapterOrderSettings.ChapterOrderSettings.save(src.context, { ...binding, useDefaultTextModel: false })
 const backup = plain(await src.sensitive.exportAiConfiguration(src.context))
 assert.doesNotMatch(JSON.stringify(backup), /secret-|aaaaaaaaaaaaaaaaaaaaaa/)
 const dst = device()
 const restorePublic = async (data, undo = dst.undo()) => {
  dst.sensitive.restoreAiBindings(dst.context, data)
  await dst.Store.restoreFromBackup(dst.context, data.translation, undo, true)
 }
 await restorePublic(backup)
 const fresh = plain(await dst.sensitive.exportAiConfiguration(dst.context))
 fresh.translation.revision = backup.translation.revision
 assert.deepEqual(fresh, backup)
 assert.equal(fresh.translation.llmSources[0].selectedRoutes[0].api, 'chat')
 await dst.Store.restoreFromBackup(dst.context, value)
 await restorePublic(backup)
 const kept = await dst.Store.load(dst.context)
 assert.equal(kept.llmSources[0].apiKey, 'secret-llm')
 assert.equal(kept.llmSources[1].codexTokens, value.llmSources[1].codexTokens)
 assert.equal(kept.otherConfigurations[0].koharuToken, 'secret-koharu')
 const moved = structuredClone(backup)
 moved.translation.llmSources[0].profile.baseUrl = 'https://other.invalid/v1'
 moved.translation.sidecarUrl = 'https://other.invalid'
 await restorePublic(moved)
 const changed = await dst.Store.load(dst.context)
 assert.equal(changed.llmSources[0].apiKey, '')
 assert.equal(changed.apiKey, '')
 assert.equal(changed.sidecarPassword, '')
 moved.translation.llmSources[0].apiKey = 'secret-injected'
 await assert.rejects(restorePublic(moved), /backup_content_invalid/)

 const pasted = translation(dst)
 pasted.sidecarUrl = 'https://sidecar.invalid/path?apiKey=secret-query'
 pasted.llmSources[0].profile.baseUrl = 'https://user:secret-inline@sidecar.invalid/v1'
 await dst.Store.restoreFromBackup(dst.context,pasted)
 assert.doesNotMatch(JSON.stringify(await dst.sensitive.exportAiConfiguration(dst.context)), /secret-/)
 const login = { username: 'fixture', password: 'secret-password' }
 await src.server.saveKomga({ ...login, baseUrl: 'https://komga.fixture.invalid', authKind: 'basic' })
 await src.server.saveKavita({ baseUrl: 'https://kavita.fixture.invalid', apiKey: 'secret-kavita' })
 await src.server.saveWebDav({ ...login, baseUrl: 'https://webdav.fixture.invalid' })
 await src.server.saveOpds({ ...login, rootUrl: 'https://opds.fixture.invalid' })
 await src.server.saveSuwayomi('https://suwayomi.fixture.invalid', 'basic', login.username, login.password)
 const initial = { schemaVersion: 1, webDavConnections: { pending: { directory: 'https://sync.invalid/dav', ...login } },
  tracker: { accounts: [{ account: { providerId: 'bangumi', status: 'connected', credentialAccountKey: 'fixture' },
   accessToken: 'secret-tracker', refreshToken: 'secret-refresh', bangumiOAuth: 'secret-oauth' }],
   providerOAuthConfigs: [{providerId: 'bangumi',clientId: 'fixture'}] },
  sourceCredentials: [{sourceId: 'fixture', storageIdentity: 'owner', sourceVersion:'1', webToken:false, value:'secret-private'}],
  sourceWebSessions: [{sourceId: 'fixture', storageIdentity: 'owner', origin: src.origin, url: src.origin+'/',
   cookie: 'sid=secret-cookie', userAgent:'fixture-agent'}] }
 await src.sensitive.restoreBackupSensitiveData(src.context, initial, src.undo())
 const saved = plain(await src.sensitive.exportBackupSensitiveData(src.context))
 for (const name of Object.keys(initial).slice(1)) assert.deepEqual(saved[name], initial[name])
 assert.equal(Object.keys(saved.remoteServers).length, 5)
 for (const item of Object.values(saved.remoteServers)) assert.ok(item.credential)
 const indexed = indexedBackupFixture()
 const pass = 'offline-only restore 2026'
 const bytes = await indexed.writeIndexedBackup({ schemaVersion:4, exportedAt:100, libraryStore:'{"comics":[]}',
  readingProgress:'{"progress":[]}', sensitiveData:saved, aiConfiguration:backup },100,pass)
 assert.doesNotMatch(Buffer.from(bytes).toString(), /secret-|sensitiveData/)
 const filename = path.join(root,'encrypted.komabk')
 fs.writeFileSync(filename,Buffer.from(bytes))
 const ref = await indexed.readIndexedBackupReference(filename)
 const opened = await indexed.readIndexedBackupPreview(ref,pass)
 const decoded = await backupDoc.parseBackupDocumentJson(await indexed.readIndexedBackupDocument(opened.reference))
 const clean = device()
 clean.preferences.set('remote', structuredClone(src.preferences.get('remote')))
 assert.equal(clean.secrets.size,0)
 clean.sensitive.restoreAiBindings(clean.context,decoded.aiConfiguration)
 await clean.sensitive.restoreBackupSensitiveData(clean.context,decoded.sensitiveData,clean.undo())
 const readBack = plain(await clean.sensitive.exportBackupSensitiveData(clean.context))
 const readRevision = readBack.translation.revision
 readBack.translation.revision = saved.translation.revision
 assert.deepEqual(readBack,saved)
 assert.equal(clean.sync.cursor,415)
 assert.equal(clean.sync.replica,'local-device')
 const undo = clean.undo()
 const fail = structuredClone(saved)
 fail.translation.llmSources[0].apiKey = 'bad'
 fail.remoteServers.kavita.credential.apiKey = 'bad'
 fail.webDavConnections.pending.password = 'bad'
 fail.tracker.accounts[0].accessToken = 'bad'
 fail.sourceCredentials[0].value = 'bad'
 const injected = clean.undo()
 clean.asset.reject = key => key.startsWith('koma.tracker.') && key.endsWith('.access_token')
 await assert.rejects(clean.sensitive.restoreBackupSensitiveData(clean.context,fail,injected), /backup_credential_write_failed/)
 assert.equal(clean.asset.reject, null)
 assert.equal(await injected.rollback(), true)
 assert.deepEqual(plain(await clean.sensitive.exportBackupSensitiveData(clean.context)),{...saved,translation:{...saved.translation,revision:readRevision}})
 fail.sourceWebSessions[0].cookie = 'sid=bad'
 fail.sourceWebSessions.push({ ...initial.sourceWebSessions[0], cookie: 'malformed' })
 await assert.rejects(clean.sensitive.restoreBackupSensitiveData(clean.context, fail, undo), /backup_credential_write_failed/)
 assert.equal(await undo.rollback(), true)
 const rolled = plain(await clean.sensitive.exportBackupSensitiveData(clean.context))
 rolled.translation.revision = saved.translation.revision
 assert.deepEqual(rolled,saved)
 const ack = clean.undo()
 clean.asset.lostAck = 'koma.reader.translation.configuration.v1'
 await assert.rejects(clean.sensitive.restoreBackupSensitiveData(clean.context,{schemaVersion:1,translation:fail.translation},ack))
 assert.equal(await ack.rollback(),true)
 assert.equal((await clean.Store.load(clean.context)).llmSources[0].apiKey,'secret-llm')
 const removed = clean.undo()
 await clean.sensitive.restoreBackupSensitiveData(clean.context,{schemaVersion:1,tracker:{accounts:[]}},removed)
 assert.equal([...clean.secrets.keys()].filter(key=>key.startsWith('koma.tracker.')).length,0)
 assert.equal(await removed.rollback(),true)
 assert.deepEqual(plain((await clean.sensitive.exportBackupSensitiveData(clean.context)).tracker),saved.tracker)
 const loginUrl = clean.origin + '/auth/login'
 clean.entry.authentication = {loginUrl}
 const overlay = clean.undo()
 await clean.sensitive.restoreBackupSensitiveData(clean.context,{schemaVersion:1,
  sourceWebSessions:[{...initial.sourceWebSessions[0],url:loginUrl,cookie:'sid=login'}]},overlay)
 assert.equal(clean.cookies.get(loginUrl),'sid=login')
 assert.equal(await overlay.rollback(),true)
 assert.equal(clean.cookies.has(loginUrl),false)
 delete clean.entry.authentication
 const repaired = clean.sync.pendingConfiguration
 clean.sync.active = { ...repaired, frontier: ['unchanged'], revision: 91 }
 delete clean.sync.pendingConfiguration
 clean.secrets.delete('koma.device-sync.v1.' + repaired.credential)
 await clean.sensitive.restoreBackupSensitiveData(clean.context, {schemaVersion: 1,
  webDavConnections: {active: initial.webDavConnections.pending}}, clean.undo())
 assert.deepEqual((await clean.sensitive.exportBackupSensitiveData(clean.context)).webDavConnections.active, initial.webDavConnections.pending)
 assert.deepEqual(clean.sync.active, {...repaired,frontier:['unchanged'], revision:91})
 const legacy = { schemaVersion: 1, translation: saved.translation, sourceCredentials: [
  {...initial.sourceCredentials[0], storageIdentity: 'other', value:'wrong'},
  {...initial.sourceCredentials[0], sourceId: 'uninstalled', value:'unused'}] }
 await clean.sensitive.restoreBackupSensitiveData(clean.context,legacy,clean.undo())
 const oldRow = {...initial.sourceCredentials[0], value:'legacy'}
 delete oldRow.storageIdentity
 const oldSecrets = {schemaVersion:1,sourceCredentials:[oldRow]}
 await clean.sensitive.restoreBackupSensitiveData(clean.context,oldSecrets,clean.undo())
 const reinstalled = clean.undo()
 await clean.sensitive.restoreBackupSensitiveData(clean.context,oldSecrets,reinstalled,undefined,
   {matchesBackupPackage:id=>id==='fixture'})
 assert.equal((await clean.sensitive.exportBackupSensitiveData(clean.context)).sourceCredentials[0].value,'legacy')
 assert.equal(await reinstalled.rollback(),true)
 assert.deepEqual((await clean.sensitive.exportBackupSensitiveData(clean.context)).sourceCredentials, initial.sourceCredentials)
})

test('chapter orders and footprints map Suwayomi identities and reject corrupt replacement', t => {
 const dir = fs.mkdtempSync(path.join(os.tmpdir(),'koma-order-'))
 t.after(() => fs.rmSync(dir,{recursive:true,force:true}))
 const env = require('./backup_roundtrip_fixture.cjs').environment(dir)
 const store = env.load('model/ChapterOrderLocalStore').chapterOrderLocalStore
 store.configure(dir)
 const comicId = 'suwayomi:old:manga:2'
 const order = {sourceId:'suwayomi:old:source:1',workId:comicId,orderedIds:['suwayomi:old:chapter:2','suwayomi:old:chapter:1']}
 store.restoreFromBackup({version:3,orders:[order]})
 const doc = {chapterOrders:store.exportForBackup(),footprints:[{sourceId:order.sourceId,comicId,mangaId:comicId}]}
 const ids = new (env.load('model/BackupSelection').SuwayomiBackupIds)({replacements:new Map([['old','new']]),conflicts:new Set()})
 ids.apply(doc,{comics:[]},{progress:[],chapters:[]},['chapterOrders','footprints'])
 assert.equal(doc.footprints[0].comicId,'suwayomi:new:manga:2')
 assert.equal(doc.chapterOrders.orders[0].orderedIds[1],'suwayomi:new:chapter:1')
 store.restoreFromBackup(doc.chapterOrders)
 assert.throws(()=>store.restoreFromBackup({version:3,orders:[{...order,orderedIds:['a','a']}]}))
 store.invalidateAfterRollback()
 assert.deepEqual(store.exportForBackup(),doc.chapterOrders)
})

test('encrypted restore keeps stage diagnostics closed and rolls back ambiguous browser and asset writes', async t => {
 const { environment, translation } = require('./backup_roundtrip_fixture.cjs')
 const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-restore-faults-'))
 t.after(() => fs.rmSync(dir, {recursive:true, force:true}))
 const e = environment(dir)
 const events = []
 e.ports.DiagnosticLogger.DiagnosticLogger.warn = (...args) => events.push(args)
 const redactor = e.ports.DiagnosticsRedactor.DiagnosticsRedactor
 const restore = (parts, undo) => e.sensitive.restoreBackupSensitiveData(e.context, {schemaVersion:1,...parts}, undo)
 const rejected = async (parts, stage, detail) => {
  const undo = e.undo()
  events.length = 0
  await assert.rejects(restore(parts,undo), err => {
   const expected = 'stage=' + stage + ' detail=' + detail
   assert.equal(err.message, 'backup_credential_write_failed:' + stage + ':' + detail)
   assert.equal(redactor.errorSummary(err),'reason=backup_credential_write_failed ' + expected)
   assert.deepEqual(events,[['backup_sensitive','restore_failed',expected]])
   assert.doesNotMatch(JSON.stringify([events,err.message,redactor.errorSummary(err)]), /fixture|https?:|alias|sid=|apiKey|Bearer/i)
   return true
  })
  assert.equal(await undo.rollback(),true)
 }
 const row = {sourceId:e.entry.sourceId,storageIdentity:'owner',origin:e.origin,url:e.origin+'/',userAgent:'fixture',cookie:'sid=a'}
 const web = e.ports['@kit.ArkWeb'].webview.WebCookieManager
 const original = web.configCookieSync
 for (const code of [17100005,24000002,'alias',undefined]) {
  web.configCookieSync = () => { throw Object.assign(Error('backup_content_invalid '+e.origin+' sid=fixture apiKey=fixture alias Bearer fixture'),{code}) }
  await rejected({sourceWebSessions:[row]},'source_web_sessions',typeof code === 'number'?'code_'+code:'unknown')
 }
 web.configCookieSync = original
 const account = {providerId:'bangumi',credentialAccountKey:'fixture',status:'invalid'}
 await rejected({tracker:{accounts:[{account}]}},'tracker','backup_content_invalid')
 const ai = translation(e)
 ai.otherConfigurations[0].multimodal = 'false'
 await rejected({translation:ai},'translation','backup_content_invalid')
 await e.server.saveKomga({username:'fixture',password:'fixture',baseUrl:e.origin,authKind:'basic'})
 const prior = (await e.server.exportBackupCredentials()).komga
 const legacy = structuredClone(prior)
 legacy.server.credentialRef = legacy.credential.credentialRef = 'komga-default-credential'
 // Historical constant refs cannot identify a particular login (c1848f213).
 await rejected({remoteServers:{komga:legacy}},'remote_servers','backup_content_invalid')
 assert.deepEqual((await e.server.exportBackupCredentials()).komga,prior)
 const savedAdd = e.asset.add
 const draft = {active:{directory:e.origin,username:'',password:''}}
 for (const [stage,parts] of [['translation',{translation:translation(e)}],
   ['remote_servers',{remoteServers:{komga:prior}}],['webdav_connections',{webDavConnections:draft}]]) {
  e.asset.add = async () => {
   e.asset.add = savedAdd
   throw Object.assign(Error('fixture '+e.origin+' alias'),{code:24000006})
  }
  await rejected(parts,stage,'code_24000006')
 }
 const count = e.secrets.size
 const storage = e.ports.DeviceSyncRuntime.appDeviceSync.storage
 let prepared = false
 storage.prepare = async () => { prepared = true }
 const load = storage.load
 storage.load = () => { assert.equal(prepared,true);return load() }
 await rejected({webDavConnections:draft,tracker:{accounts:null}},
  'tracker','backup_content_invalid')
 assert.equal(e.sync.pendingConfiguration,undefined)
 assert.equal(e.secrets.size,count)
 const undoDraft = e.undo()
 await restore({webDavConnections:draft},undoDraft)
 assert.equal(e.sync.pendingConfiguration.enabled,false)
 assert.equal(e.sync.pendingConfiguration.automatic,false)
 storage.updateInBackground = async () => {throw Error('offline rollback failed')}
 assert.equal(await undoDraft.rollback(),false)
 assert.ok(e.secrets.has('koma.device-sync.v1.'+e.sync.pendingConfiguration.credential))
 const afterDraft = e.secrets.size
 const item = {sourceId:e.entry.sourceId,sourceVersion:'1',storageIdentity:'owner',webToken:false,value:'片'.repeat(1500)}
 const add = e.asset.add
 e.asset.add = async attrs => {
  await add(attrs)
  if (Buffer.from(attrs.get('SECRET')).toString().startsWith('{"format":"private-v1"')) {
   e.asset.add = add
   throw Error('lost acknowledgement')
  }
 }
 await rejected({sourceCredentials:[item]},'source_credentials','private_restore_failed')
 assert.equal(e.secrets.size,afterDraft)
 const host = e.ports.SourcePrivateSessionHost.SourcePrivateSessionHost
 const undoRoot = e.undo()
 await restore({sourceCredentials:[{...item,value:'before'}]},e.undo())
 let publications = 0
 e.asset.add = async attrs => {
  if (Buffer.from(attrs.get('SECRET')).toString().startsWith('{"format":"private-v1"')) {
   if (++publications===1) await add(attrs)
   throw Error('lost or failed root acknowledgement')
  }
  await add(attrs)
 }
 await assert.rejects(restore({sourceCredentials:[item]},undoRoot),/source_credentials:private_restore_rollback_failed/)
 e.asset.add = add
 // If rollback could not verify the old root, both generations must remain readable.
 assert.equal(await host.readBackupValue(item.sourceId,item.storageIdentity,false),item.value)
 assert.equal(await undoRoot.rollback(),true)
 assert.equal(await host.readBackupValue(item.sourceId,item.storageIdentity,false),'before')
 const login = e.origin+'/auth/login'
 e.entry.authentication = {loginUrl:login}
 const jar = new Map()
 let flipped = false
 web.fetchCookieSync = url => {
  const inherited = ['sid=parent','sid=another']
  if (flipped) inherited.reverse()
  return [jar.get(url),...(url===login?[jar.get(row.url)]:[]),...inherited,''].filter(v=>v!==undefined).join('; ')
 }
 web.configCookieSync = (url,line,incognito,httpOnly) => {
  assert.equal(httpOnly,true)
  assert.ok(line.endsWith('; Secure; HttpOnly; Path='+new URL(url).pathname))
  if (line.includes('Max-Age=0')) jar.delete(url)
  else jar.set(url,line.split(';')[0])
 }
 const config = web.configCookieSync
 web.configCookieSync = () => {}
 await rejected({sourceWebSessions:[row]},'source_web_sessions','backup_cookie_write_failed')
 web.configCookieSync = config
 const undo = e.undo()
 await restore({sourceWebSessions:[{...row,url:login,cookie:'sid=b==; sid=a; sid=parent;; '},
  {...row,cookie:'sid=a; sid=parent; '}]},undo)
 assert.deepEqual([...jar.values()],['sid=a','sid=b=='])
 flipped = true
 assert.equal(await undo.rollback(),true)
 assert.equal(jar.size,0)
 // A parent domain can be listed first on a repeated restore. An inherited
 // match alone must not hide a silent no-op from the browser.
 web.fetchCookieSync = url => ['sid=parent', jar.get(url), 'sid=a'].filter(Boolean).join('; ')
 web.configCookieSync = () => {}
 await rejected({sourceWebSessions:[row]},'source_web_sessions','backup_cookie_write_failed')
 web.configCookieSync = config
 const first = e.undo()
 await restore({sourceWebSessions:[row]},first)
 const repeated = e.undo()
 await restore({sourceWebSessions:[row]},repeated)
 assert.equal(await repeated.rollback(),true)
 assert.equal(jar.get(row.url),'sid=a')
 assert.equal(await first.rollback(),true)
 assert.equal(jar.size,0)
 await rejected({sourceWebSessions:[{...row,url:login,cookie:'__Host-id=a'}]},'source_web_sessions','backup_content_invalid')
 assert.equal(jar.size,0)
})

test('tracker restore leaves identical assets alone and can undo rejected or unacknowledged writes', async t => {
 const { environment } = require('./backup_roundtrip_fixture.cjs')
 const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-tracker-restore-'))
 t.after(() => fs.rmSync(dir, {recursive:true, force:true}))
 const e = environment(dir)
 const account = {providerId:'bangumi',status:'connected',credentialAccountKey:'fixture'}
 const restore = (accessToken, undo) => e.sensitive.restoreBackupSensitiveData(e.context,
  {schemaVersion:1, tracker:{accounts:[{account,accessToken}]}},undo)
 await restore('original',e.undo())
 const add = e.asset.add
 let writes = 0
 e.asset.add = async () => {
  writes++
  throw Object.assign(Error('private platform error'),{code:24000006})
 }
 await restore('original',e.undo())
 assert.equal(writes,0)
 const blocked = e.undo()
 await assert.rejects(restore('different',blocked),{message:'backup_credential_write_failed:tracker:code_24000006'})
 assert.equal(await blocked.rollback(),true)
 assert.equal(writes,1)
 e.asset.add = add
 e.asset.lostAck = [...e.secrets.keys()][0]
 const uncertain = e.undo()
 await assert.rejects(restore('new',uncertain),{message:'backup_credential_write_failed:tracker:tracker_credential_write_failed'})
 assert.equal(await uncertain.rollback(),true)
 assert.equal(Buffer.from([...e.secrets.values()][0].get('SECRET')).toString(),'original')
 // On device the group store rejects critical labels in a mutation with 401.
 // Keep another credential in the same group to catch any broad removal.
 const remove = e.asset.remove
 const strict = () => { throw Object.assign(Error('unsupported tag'),{code:401}) }
 e.asset.remove = async q => {
  if (q.has('DATA_LABEL_CRITICAL_1')) strict()
  assert.ok(q.has('ALIAS') && q.has('GROUP_ID'))
  return remove(q)
 }
 e.asset.add = async attrs => {
  if (e.secrets.has(Buffer.from(attrs.get('ALIAS')).toString()) && attrs.has('DATA_LABEL_CRITICAL_1')) strict()
  return add(attrs)
 }
 await restore('replacement',e.undo())
 const other = {...account,providerId:'anilist',credentialAccountKey:'other'}
 const both = [{account,accessToken:'replacement'},{account:other,accessToken:'x'.repeat(2500)}]
 await e.sensitive.restoreBackupSensitiveData(e.context,{schemaVersion:1,tracker:{accounts:both}},e.undo())
 const removed = e.undo()
 await restore('replacement',removed)
 // The old shards must remain until commit so rollback can reuse the immutable index.
 assert.equal(e.secrets.size,3)
 assert.equal([...e.secrets.keys()].some(k => k.endsWith('.other.access_token')),false)
 assert.equal(Buffer.from([...e.secrets.values()][0].get('SECRET')).toString(),'replacement')
 assert.equal(await removed.rollback(),true)
 assert.equal((await e.sensitive.exportBackupSensitiveData(e.context)).tracker.accounts[1].accessToken,'x'.repeat(2500))
 const changeLong = (value,undo) => e.sensitive.restoreBackupSensitiveData(e.context,
  {schemaVersion:1,tracker:{accounts:[both[0],{account:other,accessToken:value}]}},undo)
 const priorKeys = [...e.secrets.keys()].sort()
 const otherKey = priorKeys.find(k=>k.includes('.anilist.') && k.endsWith('.access_token'))
 for (const value of ['short','y'.repeat(3500)]) {
  const lost = e.undo()
  e.asset.lostAck = otherKey
  await assert.rejects(changeLong(value,lost),/tracker_credential_write_failed/)
  assert.equal(await lost.rollback(),true)
  assert.deepEqual([...e.secrets.keys()].sort(),priorKeys)
  assert.equal((await e.sensitive.exportBackupSensitiveData(e.context)).tracker.accounts[1].accessToken,'x'.repeat(2500))
 }
 const commit = e.undo()
 await changeLong('z'.repeat(3500),commit)
 await commit.finish()
 assert.equal(e.secrets.size,5)
 assert.equal((await e.sensitive.exportBackupSensitiveData(e.context)).tracker.accounts[1].accessToken,'z'.repeat(3500))
})
