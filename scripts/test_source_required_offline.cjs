const assert = require('node:assert/strict')
const fs = require('node:fs')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH || require.resolve('typescript', {
  paths: [__dirname, '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor'],
}))
const actual = { sourceTextOverlay: x => x }
const { ReaderCancellation } = require('./reader_cancellation_fixture.cjs')(ts)
const os = require('node:os'), path = require('node:path')
const base = 'entry/src/main/ets/model/'
const clean = value => value.replace(/import[\s\S]*?from '[^']+'\n/g, '')
function load(source, deps) {
  const out = {}
  new Function('exports', ...Object.keys(deps), ts.transpileModule(clean(source), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }
  }).outputText)(out, ...Object.values(deps))
  return out
}
const io = { accessSync: fs.existsSync, mkdirSync: p => fs.mkdirSync(p, { recursive: true }),
  OpenMode: { READ_ONLY: 0, WRITE_ONLY: 1, CREATE: 2, TRUNC: 4 },
  openSync: (p,m) => ({ fd: fs.openSync(p,m ? 'w' : 'r') }), closeSync: f => fs.closeSync(f.fd),
  writeSync: (fd,v) => fs.writeSync(fd, typeof v === 'string' ? v : Buffer.from(v)),
  readTextSync: p => fs.readFileSync(p,'utf8'), fsyncSync: fs.fsyncSync, renameSync: fs.renameSync,
  unlinkSync: fs.unlinkSync, statSync: p => typeof p === 'number' ? fs.fstatSync(p) : fs.statSync(p),
  listFileSync: p => fs.readdirSync(p), readSync: (fd,b) => fs.readSync(fd,Buffer.from(b),0,b.byteLength,null) }
const models = load(fs.readFileSync(base+'ComicModels.ets','utf8'), {})
const persistence = load(fs.readFileSync(base+'AppFileTextPersistence.ets','utf8'), {
  fs: io, DiagnosticLogger: { exception() {} },
})
const directoryIndex = load(fs.readFileSync(base+'DownloadDirectoryIndex.ets','utf8'), { fs: io, ...persistence })
const offline = load(fs.readFileSync(base+'OfflineDownloadStore.ets','utf8'),
  { fs: io, ComicSourceKind: models.ComicSourceKind, sourceTextOverlay: actual.sourceTextOverlay,
    ...directoryIndex, ...persistence })
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-required-offline-'))
try {
  {
    const cbzSource = fs.readFileSync(base + 'OfflineDownloadCbz.ets', 'utf8')
    const tree = ts.createSourceFile('cbz.ets', cbzSource, ts.ScriptTarget.Latest, true)
    const node = tree.statements.find(item => item.name?.text === 'prepareCbzPages')
    const source = 'export ' + node.getText(tree).replace(/@Concurrent\s*/g, '')
    const format = load(fs.readFileSync(base + 'DownloadImageFormat.ets', 'utf8'), {})
    const { prepareCbzPages } = load(source, {
      fs: io, ...format, copyOfflineDownloadedPage: page => ({ ...page }),
      createOfflineDownloadFileContentHash: () => assert.fail('fixture already has a hash'),
    })
    const file = path.join(tmp, '00001.img')
    fs.writeFileSync(file, Buffer.from('89504e470d0a1a0a1011', 'hex'))
    const originalRead = io.readSync
    const originalClose = io.closeSync
    let closed = 0
    try {
      io.readSync = (fd, buffer) => fs.readSync(fd, Buffer.from(buffer), 0, Math.min(2, buffer.byteLength), null)
      io.closeSync = handle => { closed++; originalClose(handle) }
      const pages = prepareCbzPages([{ pageIndex: 0, localPath: file, contentHash: 'known' }])
      assert.equal(pages[0].archiveEntry, '00001.png')
      assert.equal(closed, 1)
      io.readSync = () => 0
      assert.equal(prepareCbzPages([{ pageIndex: 0, localPath: file, contentHash: 'known' }])[0].archiveEntry, '00001.img')
      io.readSync = () => { throw Error('fixture read failure') }
      assert.throws(() => prepareCbzPages([{ pageIndex: 0, localPath: file, contentHash: 'known' }]), /fixture read failure/)
      assert.equal(closed, 3)
    } finally { io.readSync = originalRead; io.closeSync = originalClose }
    console.log('CBZ page preparation recognizes signatures across partial reads')
  }
  {
    const serviceSource = fs.readFileSync(base + 'OfflineDownloadService.ets', 'utf8')
    const tree = ts.createSourceFile('download.ets', serviceSource, ts.ScriptTarget.Latest, true)
    const node = tree.statements.find(item => item.name?.text === 'copyDownloadPageFileWorker')
    const source = 'export ' + node.getText(tree).replace(/@Concurrent\s*/g, '')
    const format = load(fs.readFileSync(base + 'DownloadImageFormat.ets', 'utf8'), {})
    const { copyDownloadPageFileWorker } = load(source, {
      fs: io, ...format, createOfflineDownloadFileContentHash: () => 'known',
    })
    const input = path.join(tmp, 'source.img')
    const output = path.join(tmp, 'copied.img')
    const image = Buffer.from('89504e470d0a1a0a1011', 'hex')
    fs.writeFileSync(input, image)
    const originalRead = io.readSync
    const originalCopy = io.copyFileSync
    const originalClose = io.closeSync
    let closed = 0
    try {
      io.readSync = (fd, buffer) => fs.readSync(fd, Buffer.from(buffer), 0, Math.min(2, buffer.byteLength), null)
      io.copyFileSync = fs.copyFileSync
      io.closeSync = handle => { closed++; originalClose(handle) }
      const result = copyDownloadPageFileWorker(input, output)
      assert.equal(result.localPath, path.join(tmp, 'copied.png'))
      assert.deepEqual(fs.readFileSync(result.localPath), image)
      assert.deepEqual(fs.readFileSync(input), image)
      assert.equal(closed, 1)
      io.readSync = () => { throw Error('fixture read failure') }
      const failedOutput = path.join(tmp, 'failure.img')
      assert.throws(() => copyDownloadPageFileWorker(input, failedOutput), /fixture read failure/)
      assert.equal(fs.existsSync(failedOutput), false)
      assert.equal(closed, 2)
    } finally { io.readSync = originalRead; io.copyFileSync = originalCopy; io.closeSync = originalClose }
    console.log('Downloaded local page copy recognizes signatures across partial reads')
  }
  {
    const target = path.join(tmp, 'short-read.img')
    const bytes = Buffer.from([1, 2, 3, 4, 5, 6])
    fs.writeFileSync(target, bytes)
    const originalRead = io.readSync
    const originalStat = io.statSync
    const originalClose = io.closeSync
    let calls = 0
    let closes = 0
    let statSource
    try {
      io.statSync = source => { statSource = source; return typeof source === 'number' ? fs.fstatSync(source) : fs.statSync(source) }
      io.closeSync = file => { closes++; originalClose(file) }
      io.readSync = (fd, buffer) => {
        calls++
        return fs.readSync(fd, Buffer.from(buffer), 0, Math.min(2, buffer.byteLength), null)
      }
      assert.equal(offline.createOfflineDownloadFileContentHash(target), offline.createOfflineDownloadStableByteHash(bytes))
      assert.equal(calls, 3)
      assert.equal(typeof statSource, 'number')
      calls = 0
      io.readSync = (fd, buffer) => ++calls === 1 ? fs.readSync(fd, Buffer.from(buffer), 0, 2, null) : 0
      assert.throws(() => offline.createOfflineDownloadFileContentHash(target), /offline_download_file_read_incomplete/)
      assert.equal(closes, 2)
      fs.writeFileSync(target, Buffer.alloc(0))
      io.readSync = originalRead
      assert.equal(offline.createOfflineDownloadFileContentHash(target), offline.createOfflineDownloadStableByteHash(new Uint8Array(0)))
    } finally {
      io.readSync = originalRead
      io.statSync = originalStat
      io.closeSync = originalClose
      fs.unlinkSync(target)
    }
    console.log('Downloaded file hashing consumes partial reads and rejects premature EOF')
  }
  const store = new offline.OfflineDownloadStore(tmp)
  function make(id, resolved) {
    let manifest = store.createManifest(id,'chapter',1,'queued',
      { sourceKind: models.ComicSourceKind.PRIVATE_LIBRARY, sourceId:'jm',seriesId:id })
    const target = store.pageFilePath(id,'chapter','p1',0,'jpg')
    fs.writeFileSync(target, Buffer.from([1,2,3]))
    const page = {pageId:'p1',pageIndex:0,localPath:target,size:3,
      contentHash:offline.createOfflineDownloadFileContentHash(target),updatedAt:1}
    if (resolved) page.requiredImageDecodeResolved = true
    manifest = store.recordPage(manifest, page)
    manifest.status = 'downloaded'
    return store.saveManifest(manifest)
  }
  make('legacy', false)
  assert.equal(store.loadManifest('legacy','chapter').pages[0].requiredImageDecodeResolved, undefined)
  make('canonical', true)
  assert.equal(store.loadManifest('canonical','chapter').pages[0].requiredImageDecodeResolved, true)
  const file = store.manifestPath('canonical','chapter')
  const saved = JSON.parse(fs.readFileSync(file,'utf8'))
  delete saved.pages[0].requiredImageDecodeResolved
  fs.writeFileSync(file,JSON.stringify(saved))
  assert.equal(store.validateDownloadedChapter('canonical','chapter').reasonCode, 'integrity_mismatch')
  saved.pages[0].requiredImageDecodeResolved = false
  fs.writeFileSync(file,JSON.stringify(saved))
  assert.equal(store.validateDownloadedChapter('canonical','chapter').reasonCode, 'manifest_malformed')
  console.log('offline manifest preserves canonical marker, rejects tampering, reads legacy')
} finally { fs.rmSync(tmp,{recursive:true,force:true}) }

// Execute actual library serialization and hydration, including rejection of corrupt hints.
const hint = {kind:'jm_stripes_v1',rows:4}
const requiredSource=fs.readFileSync(base+'SourceRequiredImageDecode.ets','utf8')
const requiredTree=ts.createSourceFile('required.ets',requiredSource,ts.ScriptTarget.Latest,true)
const requiredNode=requiredTree.statements.find(node=>node.name?.text==='sourceRequiredImageDecode')
const required=load(requiredNode.getText(requiredTree),{ SOURCE_IMAGE_PROCESSOR_KIND: 'wasm_image_v1' })
const library = load(fs.readFileSync(base+'LibraryPersistence.ets','utf8'), {
  ...models, sourceTextOverlay: actual.sourceTextOverlay, sourceRequiredImageDecode:required.sourceRequiredImageDecode, fs:io,
})
const book = {id:'book',title:'Book',sourceKind:models.ComicSourceKind.PRIVATE_LIBRARY,sourcePath:'book',sortTitle:'book',
  preferredDirection:'left_to_right',chapterCount:1,pageCount:1,createdAt:1,updatedAt:1,lastImportedAt:1,
  chapters:[{id:'chapter',comicId:'book',title:'Chapter',index:0,sourcePath:'chapter',sortKey:'0',pageCount:1,
    createdAt:1,updatedAt:1,pages:[{id:'page',comicId:'book',chapterId:'chapter',index:0,fileName:'page',
      uri:'https://example.invalid/page',sortKey:'0',requiredImageDecode:hint}]}]}
const persisted = JSON.parse(JSON.stringify(library.persistComic(book)))
assert.deepEqual(library.hydrateComic(persisted).chapters[0].pages[0].requiredImageDecode,hint)
persisted.chapters[0].pages[0].requiredImageDecode.rows=3
assert.throws(()=>library.hydrateComic(persisted),/source_required_decode_invalid/)
console.log('library serialization preserves required decode and rejects invalid hints')

async function verifyHydration() {
  const source=fs.readFileSync(base+'SourceChapterPageHydrator.ets','utf8')
  const tree=ts.createSourceFile('hydrator.ets',source,ts.ScriptTarget.Latest,true)
  const names=['optionalSourceString','optionalSourceNumber','sourcePageImageRecord','sourcePageImageUrl',
    'sourcePageDimension','sourcePageId','pagesFromSourceRows']
  const body=names.map(name=>tree.statements.find(node=>node.name?.text===name).getText(tree)).join('\n')
  const js=ts.transpileModule(body,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText
  const hydrate=new Function('sourceRequiredImageDecode','normalizeSourceImageUrl',js+';return pagesFromSourceRows')(
    required.sourceRequiredImageDecode,value=>value)
  const rows=[{id:'p1',image:{kind:'url',url:'https://example.invalid/1',requiredImageDecode:hint}}]
  const pages=await hydrate('book','chapter',rows)
  assert.deepEqual(pages[0].requiredImageDecode,hint)
  rows[0].image.kind='text'
  await assert.rejects(hydrate('book','chapter',rows),/source_required_decode_invalid/)
  console.log('source page hydration retains valid hint and rejects non-image hint')
}
verifyHydration().catch(error=>{console.error(error);process.exitCode=1})

async function verifyDownload() {
  const format=load(fs.readFileSync(base+'DownloadImageFormat.ets','utf8'), {})
  const source=fs.readFileSync(base+'OfflineDownloadService.ets','utf8')
  const tree=ts.createSourceFile('download.ets',source,ts.ScriptTarget.Latest,true)
  const cls=tree.statements.find(node=>node.name?.text==='OfflineDownloadService')
  const method=cls.members.find(node=>node.name?.text==='writePage').getText(tree)
  const js=ts.transpileModule('class Harness {'+method+'}; exports.Harness=Harness',
    {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText
  const kinds={LOCAL_FILE_IMAGE:'local',REMOTE_URL_IMAGE:'remote',SOURCE_TEXT_REQUEST:'text'}
  let decoded=0
  const values={ReaderPageRenderKind:kinds,cacheSourceTextPageImage:async()=>'/text',
    parseComicZipPage: () => undefined,
    ...format,
    copyLocalFile:async(_from,to)=>({localPath:to}),
    fetchReaderRemoteSourceBytes:async src=>{ if(src.descriptorHint) src.requiredImageDecode=hint;return Uint8Array.from([1]).buffer },
    SourceRequiredImageDecodeService:{decodeBytes:async(_bytes,h)=>{assert.deepEqual(h,hint);decoded++;return {bytes:Uint8Array.from([2]).buffer,extension:'gif'}}},
    writeDownloadPageBytes:async(file,bytes)=>({localPath:file,size:bytes.byteLength})}
  const out={}
  new Function('exports',...Object.keys(values),js)(out,...Object.values(values))
  const worker=new out.Harness()
  const fresh=await worker.writePage({kind:'remote',descriptorHint:true},'/pages/p1.jpg', new ReaderCancellation())
  assert.equal(fresh.localPath,'/pages/p1.gif');assert.equal(fresh.requiredImageDecodeResolved,true);assert.equal(decoded,1)
  const offline=await worker.writePage({kind:'local',imageUri:'/canonical.gif',requiredImageDecode:hint,
    requiredImageDecodeResolved:true},'/pages/p2.gif', new ReaderCancellation())
  assert.equal(offline.requiredImageDecodeResolved,true);assert.equal(decoded,1)
  for (const [bytes, original, expected] of [
    [[0xff,0xd8,0xff,0xe0], '/pages/001.img', '/pages/001.jpg'],
    [[0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a], '/pages/002.jpg', '/pages/002.png'],
    [Array.from(Buffer.from('RIFF1234WEBP')), '/pages/003.img', '/pages/003.webp'],
    [Array.from(Buffer.from('GIF89a')), '/pages/004.img', '/pages/004.gif'],
    [[1,2,3], '/pages/005.img', '/pages/005.img'],
  ]) {
    values.fetchReaderRemoteSourceBytes=async()=>Uint8Array.from(bytes).buffer
    const dynamic = {}
    new Function('exports',...Object.keys(values),js)(dynamic,...Object.values(values))
    assert.equal((await new dynamic.Harness().writePage({kind:'remote'}, original, new ReaderCancellation())).localPath, expected)
  }
  const copyNode=tree.statements.find(node=>node.name?.text==='copyDownloadPageFileWorker')
  const copySource=copyNode.getText(tree).replace(/@Concurrent\s*/g,'')
  const workerJs=ts.transpileModule(copySource+'\nexports.copy=copyDownloadPageFileWorker',
    {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText
  const copyOut={}, copyIo={...io,copyFileSync:fs.copyFileSync}
  new Function('exports','fs','downloadImagePathForBytes','createOfflineDownloadFileContentHash',workerJs)(
    copyOut,copyIo,format.downloadImagePathForBytes,()=> 'fixture-hash')
  const temp=fs.mkdtempSync(path.join(os.tmpdir(),'koma-copy-image-'))
  try {
    const from=path.join(temp,'source'), target=path.join(temp,'001.img')
    fs.writeFileSync(from,Buffer.from([0xff,0xd8,0xff,0xe0,0x11]))
    const copied=copyOut.copy(from,target)
    assert.equal(copied.localPath,path.join(temp,'001.jpg'))
    assert.deepEqual(fs.readFileSync(copied.localPath),fs.readFileSync(from))
  } finally { fs.rmSync(temp,{recursive:true,force:true}) }
  await assert.rejects(worker.writePage({kind:'text',requiredImageDecode:hint},'/pages/p3.png', new ReaderCancellation()),/source_required_decode_invalid/)
  console.log('download writes canonical descriptor output and does not decode resolved local image again')
}
verifyDownload().catch(error=>{console.error(error);process.exitCode=1})

async function verifyDownloadResume() {
  const source = fs.readFileSync(base + 'OfflineDownloadService.ets', 'utf8').replace(/@Concurrent\s*/g, '')
  const sessionTree = ts.createSourceFile('session.ets', fs.readFileSync(base + 'ReaderSessionStore.ets', 'utf8'),
    ts.ScriptTarget.Latest, true)
  const chapterConfig = sessionTree.statements.find(node => node.name?.text === 'createReaderSessionConfigFromComic')
  const { createReaderSessionConfigFromComic } = load(chapterConfig.getText(sessionTree), {
    ...models, readerChapterDisplayTitle: chapter => chapter.title,
    needsSourceCatalogChronology: () => false, chapterReadingMetadataPendingFor: () => false,
    chapterReadingSortFor: () => assert.fail('Download should not read the reader chapter sort'),
    sourceChapterOrderFor: () => assert.fail('Download should not look up the source order'),
    chapterOrderLocalStore: { resolveComic: () => assert.fail('Download should not load a saved chapter order') },
  })
  let paused = false
  let pageConcurrency = 1
  let saveAsCbz = false
  let freeBytes = 0
  let archiveWrites = 0
  let storedEntries
  let nativeWriteFails = true
  let preferenceReads = 0
  const { OfflineDownloadRuntime: runtime } = load(fs.readFileSync(base + 'OfflineDownloadRuntime.ets', 'utf8'), {
    ReaderCancellation,
    BackupRestoreActivity: { runWrite: async operation => operation(), runConversionWrite: async operation => operation() },
  })
  const tasks = { execute: async (fn, ...args) => fn(...args) }
  const manifests = load(fs.readFileSync(base + 'OfflineDownloadManifestWorker.ets', 'utf8').replace(/@Concurrent\s*/g, ''),
    { ...offline, taskpool: tasks })
  const asyncIo = { ...io, copyFile: fs.promises.copyFile, stat: fs.promises.stat, rename: fs.promises.rename,
    mkdir: fs.promises.mkdir,
    open: async file => ({ fd: fs.openSync(file, 'r+') }),
    fsync: async fd => fs.fsyncSync(fd), close: async file => fs.closeSync(file.fd),
    unlink: fs.promises.unlink, rmdir: directory => fs.promises.rm(directory, { recursive: true }) }
  const cbz = load(fs.readFileSync(base + 'OfflineDownloadCbz.ets', 'utf8').replace(/@Concurrent\s*/g, ''),
    { ...offline, ...manifests, ...directoryIndex, ...persistence, taskpool: tasks, fs: asyncIo,
      ...load(fs.readFileSync(base + 'DownloadImageFormat.ets', 'utf8'), {}), OfflineDownloadRuntime: runtime,
      DiagnosticLogger: { warn() {}, exception() {} }, statfs: { getFreeSize: async () => freeBytes },
      nativeComicArchive: {
        async writeZip(destination, files) {
          archiveWrites++
          if (nativeWriteFails) throw Error('archive_insufficient_space')
          storedEntries = [{ path: 'ComicInfo.xml' }]
          const contents = []
          for (let i = 0; i < files.length; i += 2) {
            const bytes = fs.readFileSync(files[i])
            contents.push(bytes)
            storedEntries.push({ path: files[i + 1], size: bytes.length, hash: offline.createOfflineDownloadFileContentHash(files[i]) })
          }
          fs.writeFileSync(destination, Buffer.concat(contents))
        },
        listZipSync: () => storedEntries,
      } })
  const { OfflineDownloadService } = load(source, {
    ...cbz, loadDownloadSaveAsCbz: async () => saveAsCbz, loadDownloadPageConcurrency: async () => pageConcurrency,
    ...offline, ...manifests, ...directoryIndex, fs: io, taskpool: tasks, createReaderSessionConfigFromComic,
    appSourceRuntimeRegistry: { lookup: () => ({}) }, sourceDisplayName: (_id, fallback) => fallback,
    createReaderPageRenderSource: (config, index) => ({ kind: 'image', uri: '', imageUri: '', index, comicId: config.comicId }),
    ReaderPageRenderKind: { SOURCE_TEXT_REQUEST: 'text' }, OfflineDownloadRuntime: runtime,
    DiagnosticLogger: { errorSummary: error => String(error) }, BackgroundDownloadOwner: { progress() {} },
    connection: { getDefaultNetSync: () => ({ netId: 1 }) },
  })
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-download-resume-'))
  try {
    const store = new offline.OfflineDownloadStore(dir)
    const queue = {
      loadPreferences: () => { preferenceReads++; return { isPaused: paused, wifiOnly: false } },
      fromManifest: value => value, upsert() {},
    }
    const service = new OfflineDownloadService(store, queue, { filesDir: dir })
    const written = []
    service.writePage = async (page, target) => {
      written.push(page.index)
      fs.writeFileSync(target, Buffer.from([1, 2, page.index]))
      if (written.length === 2) {
        paused = true
        runtime.publish(dir)
      }
      return { size: 3, contentHash: offline.createOfflineDownloadFileContentHash(target) }
    }
    const comic = { ...book, chapters: [{ ...book.chapters[0], pageCount: 4,
      pages: Array.from({ length: 4 }, (_, index) => ({ id: 'p' + index, index })) }] }
    const trace = { info() {}, warn() {} }
    const partial = await service.runChapterDownload(comic, 'chapter', 'session', new ReaderCancellation(), trace)
    assert.equal(partial.status, 'partial')
    assert.deepEqual(store.loadManifest(comic.id, 'chapter').pages.map(page => page.pageIndex), [0, 1])
    paused = false
    preferenceReads = 0
    const completed = await service.runChapterDownload(comic, 'chapter', 'session', new ReaderCancellation(), trace)
    assert.equal(completed.status, 'downloaded')
    assert.equal(preferenceReads, 3, 'Preferences are reused across page transfers')
    assert.deepEqual(written, [0, 1, 2, 3])
    assert.equal(store.validateDownloadedChapter(comic.id, 'chapter').availablePageCount, 4)

    // Deny one checkpoint after the initial manifest and successful transfers.
    // Recovery must keep the pages and report the file error, not a network failure.
    const checkpointComic = { ...comic, id: 'checkpoint', title: 'Checkpoint' }
    const rename = io.renameSync
    let manifestWrites = 0
    try {
      io.renameSync = (from, to) => {
        if (to.startsWith(dir + '/') && to.endsWith('/manifest.json') && ++manifestWrites === 2) {
          throw Object.assign(Error('cannot rename'), { code: 13900001 })
        }
        rename(from, to)
      }
      const failed = await service.runChapterDownload(checkpointComic, 'chapter', 'session', new ReaderCancellation(), trace)
      assert.equal(failed.failureReasonCode, 'download_directory_denied')
      assert.ok(failed.downloadedPageCount > 0)
    } finally { io.renameSync = rename }
    const resumed = await service.runChapterDownload(checkpointComic, 'chapter', 'session', new ReaderCancellation(), trace)
    assert.equal(resumed.status, 'downloaded')
    assert.deepEqual(written.slice(4), [0, 1, 2, 3])

    pageConcurrency = 2
    // Hold one page open while the other finishes and the user pauses. The
    // checkpoint must retain both in-flight pages before the next run starts.
    const parallel = { ...comic, id: 'parallel' }
    const inFlight = new Map()
    const fetched = []
    let notifyFirstPair
    const firstPair = new Promise(resolve => { notifyFirstPair = resolve })
    const finishPage = (index, target) => {
      fs.writeFileSync(target, Buffer.from([3, 2, index]))
      return { size: 3, contentHash: offline.createOfflineDownloadFileContentHash(target) }
    }
    service.writePage = async (page, target) => {
      fetched.push(page.index)
      return new Promise(resolve => {
        inFlight.set(page.index, () => resolve(finishPage(page.index, target)))
        if (inFlight.size === 2) notifyFirstPair()
      })
    }
    const firstRun = service.runChapterDownload(parallel, 'chapter', 'session', new ReaderCancellation(), trace)
    let deadline
    const timedOut = new Promise((_, reject) => {
      deadline = setTimeout(() => reject(new Error('Expected two concurrent transfers')), 2000)
    })
    try {
      await Promise.race([firstPair, firstRun.then(() => assert.fail('Expected two concurrent transfers')), timedOut])
    } finally {
      clearTimeout(deadline)
    }
    assert.deepEqual(fetched, [0, 1])
    inFlight.get(1)()
    paused = true
    runtime.publish(dir)
    inFlight.get(0)()
    const pausedParallel = await firstRun
    assert.equal(pausedParallel.status, 'partial')
    assert.deepEqual(fetched, [0, 1])
    const reopened = new offline.OfflineDownloadStore(dir)
    assert.deepEqual(reopened.loadManifest(parallel.id, 'chapter').pages.map(page => page.pageIndex), [0, 1])
    paused = false
    const restarted = new OfflineDownloadService(reopened, queue, { filesDir: dir })
    restarted.writePage = async (page, target) => {
      fetched.push(page.index)
      return finishPage(page.index, target)
    }
    assert.equal((await restarted.runChapterDownload(parallel, 'chapter', 'session', new ReaderCancellation(), trace)).status, 'downloaded')
    assert.deepEqual(fetched, [0, 1, 2, 3])
    assert.equal(reopened.validateDownloadedChapter(parallel.id, 'chapter').availablePageCount, 4)
    console.log('Two concurrent page transfers are both retained on pause and reused after reopening storage')

    const activePages = new Map()
    const activeBySource = new Map()
    const sources = new Map([['first', 'one'], ['same-source', 'one'], ['other-source', 'two']])
    let releaseAll = false
    service.writePage = async (page, target) => {
      if (releaseAll) return finishPage(page.index, target)
      const sourceId = sources.get(page.comicId)
      const count = (activeBySource.get(sourceId) ?? 0) + 1
      assert.ok(count <= 2, 'Chapters share the configured limit within one source')
      activeBySource.set(sourceId, count)
      const key = `${page.comicId}:${page.index}`
      return new Promise(resolve => {
        activePages.set(key, () => {
          activePages.delete(key)
          activeBySource.set(sourceId, activeBySource.get(sourceId) - 1)
          resolve(finishPage(page.index, target))
        })
      })
    }
    const start = id => service.runChapterDownload({ ...comic, id, sourceRuntimeId: sources.get(id) }, 'chapter', id, new ReaderCancellation(), trace)
    const waitForPage = async key => {
      const end = Date.now() + 2000
      while (!activePages.has(key) && Date.now() < end) await new Promise(resolve => setTimeout(resolve, 1))
      assert.ok(activePages.has(key), `Expected active transfer ${key}`)
    }
    const first = start('first')
    await waitForPage('first:1')
    activePages.get('first:1')()
    await waitForPage('first:2')
    assert.ok(activePages.has('first:0'), 'The next page starts before the slow page finishes')
    const same = start('same-source')
    const other = start('other-source')
    await waitForPage('other-source:1')
    assert.ok(!activePages.has('same-source:0'), 'A second chapter cannot claim extra slots from the same source')
    activePages.get('first:2')()
    await waitForPage('same-source:0')
    releaseAll = true
    for (const finish of activePages.values()) finish()
    assert.deepEqual((await Promise.all([first, same, other])).map(result => result.status), Array(3).fill('downloaded'))
    console.log('Page slots refill independently, shared by same-source chapters and isolated across sources')

    const loosePages = store.loadManifest(comic.id, 'chapter').pages.map(page => page.localPath)
    const conversion = await cbz.convertDownloadedChaptersToCbz(store, comic.id, ['chapter'])
    assert.deepEqual(conversion, { converted: 0, failed: 1, insufficientSpace: 1 })
    assert.equal(archiveWrites, 0, 'A space shortage must be caught before writing the ZIP')
    assert.ok(loosePages.every(file => fs.existsSync(file)))
    assert.equal(store.validateDownloadedChapter(comic.id, 'chapter').status, 'downloaded')
    freeBytes = 10 * 1024 * 1024
    const nativeFailure = await cbz.convertDownloadedChaptersToCbz(store, comic.id, ['chapter'])
    assert.equal(nativeFailure.insufficientSpace, 1, 'Handle ENOSPC that arrives after the space check')
    assert.equal(archiveWrites, 1)
    assert.ok(loosePages.every(file => fs.existsSync(file)))

    saveAsCbz = true
    freeBytes = 0
    const interrupted = await service.runChapterDownload({ ...comic, id: 'full-volume' }, 'chapter', 'full-volume', new ReaderCancellation(), trace)
    assert.equal(interrupted.status, 'partial')
    assert.equal(interrupted.failureReasonCode, cbz.DOWNLOAD_CBZ_INSUFFICIENT_SPACE)
    const storageAfterRestart = new offline.OfflineDownloadStore(dir)
    assert.equal(storageAfterRestart.loadManifest('full-volume', 'chapter').pages.length, 4)
    freeBytes = 10 * 1024 * 1024
    nativeWriteFails = false
    const retry = new OfflineDownloadService(storageAfterRestart, queue, { filesDir: dir })
    retry.writePage = async () => assert.fail('Space recovery must reuse all completed pages')
    const recovered = await retry.runChapterDownload({ ...comic, id: 'full-volume' }, 'chapter', 'full-volume', new ReaderCancellation(), trace)
    assert.equal(recovered.status, 'downloaded')
    assert.equal(archiveWrites, 2)
    assert.equal(new Set(recovered.pages.map(page => page.localPath)).size, 1)
    assert.ok(fs.existsSync(recovered.pages[0].localPath))
    console.log('Low space keeps old downloads readable, and a retry packages the saved pages without re-fetching')

    await cbz.prepareBackgroundDownloadCbz(storageAfterRestart, comic.id, 'chapter', dir, () => true)
    assert.equal(archiveWrites, 3)
    const stillLoose = storageAfterRestart.loadManifest(comic.id, 'chapter')
    assert.ok(stillLoose.pages.every(page => page.archiveEntry === undefined && fs.existsSync(page.localPath)))
    let checkpoints = 0
    await assert.rejects(cbz.migrateDownloadedChapterToFlatCbz(storageAfterRestart, comic.id, 'chapter', true, () => true,
      dir, () => ++checkpoints === 1), /download_cbz_cleanup_pending/)
    assert.ok(storageAfterRestart.loadManifest(comic.id, 'chapter').pages.every(page =>
      page.archiveEntry === undefined && fs.existsSync(page.localPath)))
    assert.equal(archiveWrites, 3)
    assert.equal(await cbz.migrateDownloadedChapterToFlatCbz(storageAfterRestart, comic.id, 'chapter', true, () => true, dir), true)
    const migrated = storageAfterRestart.loadManifest(comic.id, 'chapter')
    assert.equal(archiveWrites, 3, 'The foreground reuses the verified background pack')
    assert.deepEqual(migrated.pages.map(page => page.pageId), stillLoose.pages.map(page => page.pageId))
    assert.ok(stillLoose.pages.every(page => !fs.existsSync(page.localPath)))
    assert.equal(new Set(migrated.pages.map(page => page.localPath)).size, 1)
  } finally { fs.rmSync(dir, { recursive: true, force: true }) }
}
verifyDownloadResume().catch(error => { console.error(error); process.exitCode = 1 })
