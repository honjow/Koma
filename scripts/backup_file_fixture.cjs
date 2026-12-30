const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const crypto = require('node:crypto')
const { createGzip, createGunzip } = require('node:zlib')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH || '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
// Share the file format and authenticated codec between storage and parity tests.
const emitted = new Map()
function evaluate(model, requireMock, json = JSON) {
 const src = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/model', model + '.ets'), 'utf8')
 if (!emitted.has(src)) emitted.set(src, ts.transpileModule(src, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
 }).outputText)
 const js = emitted.get(src)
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
 rename: fs.promises.rename, unlink: fs.promises.unlink, mkdtemp: template => fs.promises.mkdtemp(template.replace(/XXXXXX$/, '')),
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

const format = evaluate('BackupFileFormat', name => ({
 '@kit.ArkTS': arkTS, '@kit.CoreFileKit': { fileIo: fileIoBytes },
 '@kit.BasicServicesKit': zlibKit, './BackupDocumentJson': backupDoc, './BackupGzipStream': backupGzip,
 '@kit.CryptoArchitectureKit': { cryptoFramework: { createMd() {
  const hash = crypto.createHash('sha256')
  return { updateSync: ({ data }) => hash.update(data), digestSync: () => ({ data: hash.digest() }) }
 } } },
})[name])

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

function indexedBackupFixture(fixture = backupEncryptionFixture(), read = fileIoBytes.read, documentCodec = backupDoc, preview) {
 const encryptionKit = {
  ...fixture.encryption,
  BackupEncryptionService: class { constructor() { return fixture.service } },
 }
 const analysis = preview ?? evaluate('BackupPreviewAnalysis', name => ({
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
 '@kit.CoreFileKit': { fileIo: { ...fileIoBytes, mkdir: require('./backup_roundtrip_fixture.cjs').mkdir } },
 '@kit.ArkTS': arkTS,
})[name])

module.exports = { evaluate, exactBytes, fileIoBytes, arkTS, backupDoc, zlibKit, backupGzip, format,
 backupPreviewReader, backupEncryptionFixture, indexedBackupFixture, BackupRestoreAttachments }
