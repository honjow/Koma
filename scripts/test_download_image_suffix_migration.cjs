// Exercise real manifests and files, including interrupted and failed renames.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.resolve(__dirname, '../entry/src/main/ets/model')
function load(name, deps = {}) {
  const source = fs.readFileSync(path.join(root, name + '.ets'), 'utf8').replace(/@Concurrent\s*/g, '')
  const module = { exports: {} }
  new Function('require', 'module', 'exports', ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  }).outputText)(key => { assert.ok(Object.hasOwn(deps, key), key); return deps[key] }, module, module.exports)
  return module.exports
}
let failRename = ''
const io = {
  accessSync: fs.existsSync, mkdirSync: p => fs.mkdirSync(p, { recursive: true }),
  OpenMode: { READ_ONLY: 0, WRITE_ONLY: 1, CREATE: 2, TRUNC: 4 },
  openSync: (p, mode) => ({ fd: fs.openSync(p, mode ? 'w' : 'r') }), closeSync: f => fs.closeSync(f.fd),
  readTextSync: p => fs.readFileSync(p, 'utf8'), writeSync: fs.writeSync, fsyncSync: fs.fsyncSync,
  renameSync: (from, to) => { if (to.endsWith(failRename) && failRename) throw Error('fixture rename failure'); fs.renameSync(from, to) },
  unlinkSync: fs.unlinkSync, statSync: p => typeof p === 'number' ? fs.fstatSync(p) : fs.statSync(p), listFileSync: fs.readdirSync,
  readSync: (fd, array) => fs.readSync(fd, Buffer.from(array), 0, array.byteLength, null),
}
const logger = { exception() {}, info() {}, warn() {} }
const persistence = load('AppFileTextPersistence', { '@kit.ArkTS': { buffer: Buffer }, '@kit.CoreFileKit': { fileIo: io }, '../diagnostics/DiagnosticLogger': { DiagnosticLogger: logger } })
const index = load('DownloadDirectoryIndex', { '@kit.CoreFileKit': { fileIo: io }, './AppFileTextPersistence': persistence })
const overlays = load('SourceTextOverlay')
const models = load('ComicModels', { '../i18n/AppStrings': { AppStrings: { get: x => x } } })
const storeModule = load('OfflineDownloadStore', { '@kit.CoreFileKit': { fileIo: io }, './SourceTextOverlay': overlays,
  './AppFileTextPersistence': persistence, './DownloadDirectoryIndex': index, './ComicModels': models,
  '../import/ComicZipPage': {}, '../import/NativeArchiveExtraction': {} })
const format = load('DownloadImageFormat')
assert.equal(format.downloadImageExtension(Buffer.from('000000186674797061766966000000006d696631', 'hex')), 'avif')
assert.equal(format.downloadImageExtension(Buffer.from('00000014667479706d69663100000000', 'hex')), 'heif')
assert.equal(format.downloadImageExtension(Buffer.from('00000014667479706865696300000000', 'hex')), 'heic')
const migration = load('OfflineDownloadImageMigration', { '@kit.CoreFileKit': { fileIo: io },
  '../diagnostics/DiagnosticLogger': { DiagnosticLogger: logger }, './AppFileTextPersistence': persistence,
  './DownloadImageFormat': format, './DownloadDirectoryIndex': index, './OfflineDownloadStore': storeModule })
const layout = load('DownloadLayoutMigration', { '@kit.CoreFileKit': { fileIo: io },
  './OfflineDownloadStore': storeModule, './AppFileTextPersistence': persistence,
  '../diagnostics/DiagnosticLogger': { DiagnosticLogger: logger }, './DownloadDirectoryIndex': index })
const worker = load('OfflineDownloadImageMigrationWorker', { '@kit.CoreFileKit': { fileIo: io },
  '../diagnostics/DiagnosticLogger': { DiagnosticLogger: logger }, './AppFileTextPersistence': persistence,
  './DownloadDirectoryIndex': index, './DownloadLayoutMigration': layout,
  './OfflineDownloadImageMigration': migration, './OfflineDownloadStore': storeModule })
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-suffix-migration-'))
async function main() {
  const storage = path.join(tmp, 'public'), app = path.join(tmp, 'private')
  fs.mkdirSync(storage); fs.mkdirSync(app)
  const store = new storeModule.OfflineDownloadStore(storage, app)
  function chapter(id) {
    let m = store.createManifest('book', id, 2, 'downloaded', undefined, { comicTitle: 'Test', chapterTitle: id })
    const samples = [Buffer.from('ffd8ffe0112233', 'hex'), Buffer.from('89504e470d0a1a0a1011', 'hex')]
    samples.forEach((data, n) => {
      const file = store.pageFilePath('book', id, 'p'+n, n, 'img')
      fs.writeFileSync(file, data)
      m = store.recordPage(m, { pageId:'p'+n, pageIndex:n, localPath:file, size:data.length,
        contentHash:storeModule.createOfflineDownloadFileContentHash(file), updatedAt:1 })
    })
    return store.saveManifest(m)
  }
  chapter('success')
  const orphan = path.join(store.chapterDir('book', 'success'), '00001-old.img')
  fs.writeFileSync(orphan, Buffer.from('ffd8ffe0112233', 'hex'))
  const originalRead = io.readSync
  try {
    io.readSync = (fd, array) => fs.readSync(fd, Buffer.from(array), 0, Math.min(2, array.byteLength), null)
    assert.equal(migration.migrateOfflineChapterImageSuffixes(store, 'book', 'success'), 3)
  } finally { io.readSync = originalRead }
  assert.equal(fs.existsSync(orphan), false)
  assert.equal(fs.readFileSync(orphan.replace(/\.img$/, '.jpg')).toString('hex'), 'ffd8ffe0112233')
  let result = store.validateDownloadedChapter('book', 'success')
  assert.equal(result.status, storeModule.OfflineDownloadedChapterStatus.DOWNLOADED)
  assert.deepEqual(result.manifest.pages.map(p => path.extname(p.localPath)), ['.jpg', '.png'])
  assert.ok(result.manifest.pages.every(p => fs.existsSync(p.localPath)))
  assert.equal(migration.migrateOfflineChapterImageSuffixes(store, 'book', 'success'), 0)
  chapter('failed')
  failRename = '002.png'
  assert.throws(() => migration.migrateOfflineChapterImageSuffixes(store, 'book', 'failed'), /fixture rename failure/)
  failRename = ''
  result = store.validateDownloadedChapter('book', 'failed')
  assert.equal(result.status, storeModule.OfflineDownloadedChapterStatus.DOWNLOADED)
  assert.ok(result.manifest.pages.every(p => p.localPath.endsWith('.img') && fs.existsSync(p.localPath)))
  assert.equal(migration.migrateOfflineChapterImageSuffixes(store, 'book', 'failed'), 2)
  const interrupted = chapter('interrupted'), dir = store.chapterDir('book', 'interrupted')
  const oldPath = interrupted.pages[0].localPath, newPath = oldPath.replace(/\.img$/, '.jpg')
  fs.writeFileSync(path.join(dir, '.koma/image-suffix-migration.json'), JSON.stringify({ version:1,
    renames:[{oldName:path.basename(oldPath),newName:path.basename(newPath)}] }))
  fs.renameSync(oldPath, newPath)
  assert.equal(migration.migrateOfflineChapterImageSuffixes(store, 'book', 'interrupted'), 2)
  assert.equal(store.validateDownloadedChapter('book', 'interrupted').status, storeModule.OfflineDownloadedChapterStatus.DOWNLOADED)
  const collision = chapter('collision'), existing = collision.pages[0].localPath.replace(/\.img$/, '.jpg')
  fs.writeFileSync(existing, Buffer.from('owned external file'))
  assert.equal(migration.migrateOfflineChapterImageSuffixes(store, 'book', 'collision'), 1)
  assert.equal(fs.readFileSync(existing, 'utf8'), 'owned external file')
  assert.ok(fs.existsSync(collision.pages[0].localPath))
  assert.equal(store.validateDownloadedChapter('book', 'collision').status, storeModule.OfflineDownloadedChapterStatus.DOWNLOADED)

  // A migrated root reopens with its existing index and asset paths. Reaching
  // any chapter or page filesystem operation during launch fails this check.
  const prepared = worker.prepareOfflineDownloadLayout(storage, app, '{}')
  assert.match(prepared, /layout_complete=true/)
  const marker = layout.offlineDownloadLayoutCompletionPath(app)
  assert.ok(!fs.readFileSync(marker, 'utf8').includes(storage))
  fs.writeFileSync(marker, storage) // prior completion marker, already repaired
  assert.equal(layout.hasPreparedOfflineDownloadLayout(storage, app), true)
  assert.ok(!fs.readFileSync(marker, 'utf8').includes(storage))
  // The transfer to DOWNLOAD is complete. A stale locator must never direct
  // I/O, even when it points at another readable directory.
  const statePath = path.join(app, '.koma-content-storage.v1.json')
  const unrelated = fs.mkdtempSync(path.join(tmp, 'unrelated-'))
  fs.writeFileSync(statePath, JSON.stringify({
    schemaVersion: 1, rootPath: unrelated, rootUri: 'file://' + unrelated, migrationComplete: true,
  }))
  fs.writeFileSync(statePath + '.tmp', 'unfinished')
  const calls = []
  for (const method of ['accessSync', 'readTextSync', 'statSync', 'listFileSync']) {
    const operate = io[method]
    io[method] = file => { calls.push([method, file]); return operate(file) }
  }
  const downloadUri = 'file://docs/storage/Users/currentUser/Download/com.honjow.koma'
  let pickCount = 0
  const content = load('KomaContentStorage', {
    '@kit.CoreFileKit': {
      fileIo: io,
      picker: {
        DocumentSaveOptions: class {}, DocumentPickerMode: { DOWNLOAD: 1 },
        DocumentViewPicker: class {
          async save(options) {
            assert.equal(options.pickerMode, 1)
            if (++pickCount === 1) throw Object.assign(new Error('unavailable'), { code: 13900012 })
            return [pickCount === 2 ? 'file://' + unrelated : downloadUri]
          }
        },
      },
      fileUri: { FileUri: class {
        constructor(uri) { this.path = uri === downloadUri ? storage : uri.slice('file://'.length) }
      } },
    },
    '../common/Constants': { KOMA_BUNDLE_NAME: 'com.honjow.koma' },
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: logger },
  })
  const context = { filesDir: app }
  assert.equal(content.komaContentStorageBase(context), storage)
  assert.equal(content.komaContentStorageUri(), downloadUri)
  assert.equal(pickCount, 0)
  content.discardObsoleteStorageLocator(context)
  assert.equal(fs.existsSync(statePath) || fs.existsSync(statePath + '.tmp'), false)
  for (let i = 1; i <= 3; i++) {
    const roots = await Promise.all([content.ensureKomaContentStorageBase(context), content.ensureKomaContentStorageBase(context)])
    assert.deepEqual(roots, [storage, storage])
    assert.equal(pickCount, i)
  }
  assert.equal(await content.ensureKomaContentStorageBase(context), storage)
  assert.equal(pickCount, 3)
  assert.deepEqual(fs.readdirSync(unrelated), [])
  assert.ok(calls.every(([method, file]) => !file.startsWith(storage + '/') &&
    !file.startsWith(unrelated) && !file.startsWith(path.join(app, 'downloads')) &&
    !(method === 'readTextSync' && file.startsWith(statePath)) && !file.endsWith('index.v1.json')), JSON.stringify(calls))
  assert.equal(worker.prepareOfflineDownloadLayout(storage, app, '{}'), 'already_complete')
  assert.equal(layout.hasPreparedOfflineDownloadLayout(storage + '/other', app), false)
  fs.unlinkSync(marker)
  assert.equal(layout.hasPreparedOfflineDownloadLayout(storage, app), false)
  const flat = chapter('flat chapter')
  const visible = store.chapterDir('book', flat.chapterId)
  const packagePath = path.join(store.comicDir('book'), 'flat chapter.cbz')
  for (const page of flat.pages) {
    page.archiveEntry = path.basename(page.localPath)
    page.localPath = packagePath
  }
  store.saveManifest(flat)
  fs.rmSync(visible, { recursive: true })
  // A reinstall rebuilds the private index from public manifests. A packed
  // chapter has a stable name, but no matching folder of loose images.
  const reinstalled = path.join(tmp, 'reinstalled')
  fs.mkdirSync(reinstalled)
  assert.match(worker.prepareOfflineDownloadLayout(storage, reinstalled, '{}'), /failures=0 layout_complete=true/)
  assert.equal(layout.hasPreparedOfflineDownloadLayout(storage, reinstalled), true)
  assert.equal(fs.existsSync(visible), false)
  const rebuilt = index.loadOrScanDownloadDirectoryIndex(path.join(storage, 'downloads'), path.join(tmp, 'index-copy'))
  assert.equal(rebuilt.comics.book.chapters[flat.chapterId].directory, 'flat chapter')
  const legacyIndex = path.join(storage, 'downloads', index.DOWNLOAD_INDEX_FILE_NAME)
  const oldIndexBytes = JSON.stringify(rebuilt)
  fs.writeFileSync(legacyIndex, oldIndexBytes)
  const inspections = load('OfflineDownloadManifestWorker', {
    '@kit.ArkTS': { taskpool: { execute: async (work, ...args) => work(...args) } },
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: logger }, './OfflineDownloadStore': storeModule,
    './DownloadDirectoryIndex': index,
  })
  const newRuntime = path.join(tmp, 'inspection-only')
  assert.deepEqual(await inspections.inspectIndexedChaptersAsync(storage, newRuntime, [
    { comicId: 'book', chapterId: 'success' }, { comicId: 'book', chapterId: 'never-downloaded' },
  ]), [{ comicId: 'book', chapterId: 'success', status: storeModule.OfflineDownloadStatus.DOWNLOADED }])
  assert.equal(fs.readFileSync(legacyIndex, 'utf8'), oldIndexBytes, 'observers cannot consume the legacy index')
  assert.equal(fs.existsSync(newRuntime), false, 'observers cannot create a replacement index')
  const downloadRoot = path.join(storage, 'downloads')
  const liveIndexDir = storeModule.offlineDownloadIndexDirectory(storage, app)
  const stale = index.prepareDownloadDirectoryIndex(downloadRoot, liveIndexDir)
  fs.appendFileSync(legacyIndex, ' ')
  assert.equal(index.adoptDownloadDirectoryIndex(downloadRoot, liveIndexDir, stale), false)
  assert.equal(fs.readFileSync(legacyIndex, 'utf8'), oldIndexBytes + ' ')
  assert.equal(await inspections.openLiveDownloadStore(storage, app, () => false), undefined)
  assert.equal(fs.existsSync(legacyIndex), true, 'a restore or pause can invalidate the waiting batch')
  const live = await inspections.openLiveDownloadStore(storage, app, () => true)
  assert.equal(live.loadManifest('book', 'success').status, storeModule.OfflineDownloadStatus.DOWNLOADED)
  assert.equal(fs.existsSync(legacyIndex), false, 'only the live owner retires the legacy mapping')
  const next = store.createManifest('book', 'another chapter', 1, 'queued', undefined,
    { comicTitle: 'Test', chapterTitle: 'flat chapter' })
  assert.equal(path.basename(store.chapterDir('book', next.chapterId)), 'flat chapter (2)')
  // The new work has the same title as an existing download. A failed first
  // chapter must neither claim the existing work nor allocate a third folder on retry.
  const first = owner => owner.createManifest('other', 'one', 1, 'queued', undefined,
    { comicTitle: 'Test', chapterTitle: 'First' })
  const destination = path.join(downloadRoot, 'Test (2)', 'First')
  const mkdir = io.mkdirSync
  try {
    io.mkdirSync = p => {
      if (p === destination) throw Object.assign(new Error('denied'), { code: 13900001 })
      return mkdir(p)
    }
    assert.throws(() => first(live), /download_directory_denied/)
  } finally { io.mkdirSync = mkdir }
  const reopened = await inspections.openLiveDownloadStore(storage, app, () => true)
  first(reopened)
  assert.equal(reopened.chapterDir('other', 'one'), destination)
  assert.equal(reopened.loadManifest('book', 'success').status, storeModule.OfflineDownloadStatus.DOWNLOADED)
  console.log('PASS: formats, recovery, collisions and cold startup without chapter or page reads')
}
main().finally(() => fs.rmSync(tmp, { recursive: true, force: true })).catch(error => {
  console.error(error)
  process.exitCode = 1
})
