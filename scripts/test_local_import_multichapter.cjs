const assert = require('node:assert/strict')
const test = require('node:test')
const fs = require('node:fs')
const path = require('node:path')
const { createHash, randomUUID } = require('node:crypto')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.resolve(__dirname, '../entry/src/main/ets')
function load(file, ports = {}) {
  const js = ts.transpileModule(fs.readFileSync(path.join(root, file + '.ets'), 'utf8').replace(/@Concurrent\s*/g, ''), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const exports = {}
  new Function('require', 'exports', js)(name => {
    if (name === '../Sha256') return load('Sha256', ports)
    if (name === './ManagedLocalArchive') return load('import/ManagedLocalArchive', ports)
    if (!Object.hasOwn(ports, name)) throw Error('Unexpected import: ' + name)
    return ports[name]
  }, exports)
  return exports
}
const models = load('model/ComicModels')
const pdf = load('import/PdfPageService', { '@kit.ArkTS': {}, '@kit.PDFKit': {}, '@kit.ImageKit': {} })
const zipPage = load('import/ComicZipPage', {
  '@kit.CoreFileKit': {},
  '@kit.ArkTS': {}, './ImageSortUtils': load('import/ImageSortUtils'), './NativeArchiveExtraction': { nativeComicArchive: {
    readZipEntry: async (_path, entry) => Uint8Array.from(Buffer.from(entry)).buffer,
  } },
})
const cryptoKit = { cryptoFramework: { createMd(algorithm) {
  const digest = createHash(algorithm)
  return { update: async blob => digest.update(blob.data), digest: async () => ({ data: new Uint8Array(digest.digest()) }) }
} } }
const api = load('import/LocalImportCommitService', {
  // The ZIP port supplies the entry name as its bytes. Hash those same
  // bytes on the extracted-file side, preserving CoreFileKit's hex format.
  '@kit.CoreFileKit': { hash: { hash: async (file, algorithm) =>
    createHash(algorithm).update(path.basename(file)).digest('hex').toUpperCase() } },
  '@kit.CryptoArchitectureKit': cryptoKit,
  '@kit.ArkTS': { util: { generateRandomUUID: () => 'new-id' } },
  '../model/ComicModels': models, '../model/BackupRestoreActivity': {}, '../model/LibraryPersistence': {},
  './PdfPageService': pdf, './ComicZipPage': zipPage, './ImageSortUtils': load('import/ImageSortUtils'),
})
const sameOrder = () => new Map([[0, 0], [1, 1], [2, 2]])
function comic(id, root) {
  const chapters = ['one', 'two', 'three'].map((name, index) => ({ id: `${id}-${name}`, comicId:id,
    title:name,index,sourcePath:'file://book.zip#'+name,pages:[{ id:`${id}-${name}-p`,comicId:id,chapterId:`${id}-${name}`,index:0,
      uri:`file://${root}/${name}.jpg` }],pageCount:1,createdAt:1 }))
  return { id,title:'Title',sortTitle:'title',sourceKind:models.ComicSourceKind.LOCAL_ARCHIVE,
    localImportOrigin:{kind:'archive',sourceUris:['file://book.zip']},chapters,createdAt:1 }
}

test('archive cleanup reclaims unreferenced copies and keeps files with another owner', async () => {
  const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-archive-cleanup-'))
  const parent = path.join(temporary, 'import')
  const native = fs.promises
  const cleanup = load('import/LegacyZipImportMigration', {
    '@kit.ArkTS': {}, '../model/LibraryRdbStorage': {}, '../model/UserDataDatabase': {},
    '@kit.CoreFileKit': { fileIo: {
      lstat: async filename => {
        try { return await native.lstat(filename) } catch (error) {
          if (error.code === 'ENOENT') error.code = 13900002
          throw error
        }
      },
      listFile: native.readdir,
      rmdir: filename => native.rm(filename, { recursive: true }),
      unlink: native.unlink,
    } },
    '../diagnostics/DiagnosticLogger': {}, '../model/AppFileTextPersistence': {}, '../model/BackupRestoreActivity': {},
    '../model/ComicModels': models, '../model/KomaContentStorage': {}, '../model/OfflineDownloadStore': {},
    '../model/LocalLibraryFolderContract': {}, './ArchiveExtractionService': { ArchiveExtractionService: class {} },
    './ComicZipPage': zipPage, './LocalImportCoordinator': {}, './LocalImportCommitService': api, './PdfPageService': pdf,
  }).reclaimUnusedImportArchives
  const stage = (number, files) => {
    const directory = path.join(parent, `v1-12345678-1234-4000-8000-${String(number).padStart(12, '0')}`)
    for (const name of files) {
      const filename = path.join(directory, name)
      fs.mkdirSync(path.dirname(filename), { recursive: true })
      fs.writeFileSync(filename, 'sample')
    }
    return directory
  }
  try {
    const orphan = stage(1, ['archive.zip', 'extract/page.jpg'])
    const retained = stage(2, ['archive.zip'])
    const publicFolder = stage(3, ['archive.zip'])
    const extraUserFile = stage(4, ['archive.zip', 'my-photo.jpg'])
    const importedImages = stage(5, ['extract/image.jpg'])
    const oldCache = path.join(parent, 'old-comic-1234abcd')
    fs.mkdirSync(path.join(oldCache, 'extract'), { recursive: true })
    fs.writeFileSync(path.join(oldCache, 'extract', 'old.jpg'), 'old page')
    const original = path.join(temporary, 'original.cbz')
    fs.writeFileSync(original, 'original')
    fs.symlinkSync(temporary, path.join(parent, 'v1-12345678-1234-4000-8000-999999999999'))
    const references = new Set([path.basename(retained)])
    assert.equal(await cleanup(parent, true, references, [publicFolder], () => false), 0)
    assert.equal(await cleanup(parent, true, references, [publicFolder], () => true), 2)
    assert.equal(fs.existsSync(orphan), false)
    assert.equal(fs.existsSync(oldCache), false)
    for (const expected of [retained, publicFolder, extraUserFile, importedImages]) assert.equal(fs.existsSync(expected), true)
    assert.equal(fs.readFileSync(original, 'utf8'), 'original')
  } finally {
    fs.rmSync(temporary, { recursive: true, force: true })
  }
})

test('PDF parse failures release the document in inspection, rendering and bookmark reads', async () => {
  let opened = 0
  let released = 0
  const service = load('import/PdfPageService', {
    '@kit.ArkTS': { taskpool: { execute: async (worker, ...args) => worker(...args) } },
    '@kit.PDFKit': { pdfService: { ParseResult: { PARSE_SUCCESS: 0 }, PdfDocument: class {
      loadDocument() { opened++; return 2 }
      releaseDocument() { released++ }
    } } },
    '@kit.ImageKit': {},
  })

  await assert.rejects(service.inspectPdf('/broken.pdf'), /pdf_open_failed_2/)
  await assert.rejects(service.renderPdfPage('/broken.pdf', 0), /pdf_open_failed_2/)
  assert.deepEqual(await service.readPdfBookmarks('/broken.pdf'), [])
  assert.equal(opened, 3)
  assert.equal(released, opened)
})

test('PDF rendering releases pixels, page and document even if the packer release fails', async () => {
  const releases = []
  let failPackerRelease = false
  const pixels = { release: async () => { releases.push('pixels') } }
  const service = load('import/PdfPageService', {
    '@kit.ArkTS': { taskpool: { execute: async (worker, ...args) => worker(...args) } },
    '@kit.PDFKit': { pdfService: { ParseResult: { PARSE_SUCCESS: 0 }, PdfMatrix: class {}, PdfDocument: class {
      loadDocument() { return 0 }
      getPageCount() { return 1 }
      getPage() {
        return { getWidth: () => 400, getHeight: () => 600, getAreaPixelMap: () => pixels,
          release: () => { releases.push('page') } }
      }
      releaseDocument() { releases.push('document') }
    } } },
    '@kit.ImageKit': { image: { createImagePacker: () => ({ packToData: async () => new ArrayBuffer(1), release: async () => {
      releases.push('packer')
      if (failPackerRelease) throw Error('packer release failed')
    } }) } },
  })

  const cover = await service.renderPdfPage('/valid.pdf', 0)
  assert.equal(cover.byteLength, 1)
  failPackerRelease = true
  await assert.rejects(service.renderPdfPage('/valid.pdf', 0), /packer release failed/)
  assert.deepEqual(releases, ['packer', 'pixels', 'page', 'document', 'packer', 'pixels', 'page', 'document'])
})

test('archive batch commits each book and continues after extraction and persistence failures', async () => {
  const seen = []
  const uris = ['First.cbz', 'Locked.pdf', 'WriteFailed.cbz', 'Last.pdf']
  const imported = load('import/LocalImportCoordinator', {
    '@kit.CoreFileKit': {
      fileIo: { rmdir: async root => { seen.push('remove ' + root) } },
      picker: {
        DocumentSelectOptions: class {},
        DocumentViewPicker: class {
          async select(options) {
            assert.equal(options.maxSelectNumber, 100)
            assert.ok(options.fileSuffixFilters[0].includes('.pdf'))
            return uris
          }
        },
      },
    },
    '@kit.ArkTS': {},
    '../diagnostics/DiagnosticLogger': {},
    '../i18n/AppStrings': {},
    '../model/KomaContentStorage': { ensureKomaContentStorageBase: async () => '/sandbox' },
    '../model/LocalLibraryFolderContract': {},
    '../model/LocalLibraryFolderAccessService': {},
    './ArchiveExtractionService': {},
    './ComicZipPage': zipPage,
    './ImageSortUtils': load('import/ImageSortUtils'),
    './LocalLibraryFolderDiscovery': {},
    './LocalImageImportService': {},
    './LocalImportDebugModels': load('import/LocalImportDebugModels'),
  })
  const coordinator = new imported.LocalImportCoordinator({})
  coordinator.importPickedArchive = async ({ sourceUri }) => {
    seen.push('prepare ' + sourceUri)
    if (sourceUri === 'Locked.pdf') throw Error('pdf_password_required')
    return { cacheRootDir: '/sandbox/import/' + sourceUri, extractionResult: { importResult: { comic: { id: sourceUri } } } }
  }
  const canceled = await coordinator.pickAndImportArchives({ filesDir: '/sandbox' }, assert.fail, assert.fail,
    async count => { assert.equal(count, uris.length); return undefined })
  assert.deepEqual(canceled, { succeededCount: 0, failedCount: 0, passwordRequiredCount: 0 })
  assert.deepEqual(seen, [], 'Canceling the storage choice must not create a copy or start an import')
  const result = await coordinator.pickAndImportArchives({ filesDir: '/sandbox' }, async work => {
    seen.push('commit ' + work.id)
    if (work.id === 'WriteFailed.cbz') throw Error('write failed')
  })
  assert.deepEqual(result, { succeededCount: 2, failedCount: 2, passwordRequiredCount: 1 })
  assert.deepEqual(seen, [
    'prepare First.cbz', 'commit First.cbz', 'prepare Locked.pdf', 'prepare WriteFailed.cbz',
    'commit WriteFailed.cbz', 'remove /sandbox/import/WriteFailed.cbz', 'prepare Last.pdf', 'commit Last.pdf',
  ])
})

test('a copy, a linked file and its renamed original carry progress only across identical pages', async () => {
  const copy = comic('old','/managed')
  const linked = comic('linked','/ignored')
  const digest = 'c'.repeat(64)
  linked.localImportOrigin.linkedArchiveHash = digest
  linked.chapters.forEach((chapter, i) => { chapter.pages[0].uri = 'koma-linked-page://' + digest + '/' + i + '/0' })
  const copyHash = async work => { assert.equal(work, copy); return digest }
  const matches = await api.matchLocalImportChapters(copy, linked, copyHash)
  assert.deepEqual(matches, sameOrder())
  const merged = api.mergeLocalImport(copy, linked, matches)
  assert.equal(merged.chapters[1].pages[0].id, 'old-two-p')
  assert.equal(merged.localImportOrigin.linkedArchiveHash, digest)
  const renamed = structuredClone(merged)
  renamed.localImportOrigin.sourceUris = ['file://renamed.zip']
  assert.deepEqual(await api.matchLocalImportChapters(merged, renamed, assert.fail), sameOrder())
  assert.deepEqual(await api.matchLocalImportChapters(renamed, copy, copyHash), sameOrder())
  renamed.localImportOrigin.linkedArchiveHash = 'd'.repeat(64)
  assert.equal((await api.matchLocalImportChapters(merged, renamed, assert.fail)).size, 0)
})

test('reimporting the same multi-chapter archive keeps every chapter and page identity', async () => {
  const old = comic('old','/old'), fresh = comic('fresh','/new')
  fresh.author = 'Archive author'
  old.coverUri = old.chapters[1].pages[0].uri
  assert.deepEqual(await api.matchLocalImportChapters(old, fresh), sameOrder())
  const merged = api.mergeLocalImport(old,fresh,sameOrder())
  assert.deepEqual(merged.chapters.map(chapter => chapter.id),['old-one','old-two','old-three'])
  assert.deepEqual(merged.chapters.map(chapter => chapter.pages[0].id),['old-one-p','old-two-p','old-three-p'])
  assert.equal(merged.coverUri,'file:///new/two.jpg')
  assert.equal(merged.chapters[2].pages[0].comicId,'old')
  assert.equal(merged.author,'Archive author')
})
test('reimport does not replace a user-edited author', () => {
  const old = comic('old','/old'), fresh = comic('fresh','/new')
  old.author = 'Custom'; fresh.author = 'Archive author'
  assert.equal(api.mergeLocalImport(old,fresh,sameOrder()).author,'Custom')
})
test('reimport fills a missing description but preserves an existing one', () => {
  const old = comic('old','/old'), fresh = comic('fresh','/new')
  fresh.subtitle = 'Archive description'
  assert.equal(api.mergeLocalImport(old,fresh,sameOrder()).subtitle,'Archive description')
  const oldWithDescription = comic('old','/old'), newer = comic('fresh','/new')
  oldWithDescription.subtitle = 'Previously saved'; newer.subtitle = 'Archive description'
  assert.equal(api.mergeLocalImport(oldWithDescription,newer,sameOrder()).subtitle,'Previously saved')
})
test('PDF reimport compares the original document and keeps page identities', async () => {
  const old = comic('old','/old'), fresh = comic('fresh','/new')
  for (const [value, rootPath] of [[old, '/old'], [fresh, '/new']]) {
    value.chapters.forEach((chapter, index) => { chapter.pages[0].uri = pdf.pdfPageUri(rootPath + '/book.pdf', index) })
  }
  assert.deepEqual(await api.matchLocalImportChapters(old, fresh), sameOrder())
  assert.equal(api.mergeLocalImport(old, fresh, sameOrder()).chapters[1].pages[0].id, 'old-two-p')
  fresh.chapters[1].pages[0].uri = pdf.pdfPageUri('/new/book.pdf', 9)
  assert.deepEqual(await api.matchLocalImportChapters(old, fresh), new Map([[0, 0], [2, 2]]))
})
test('PDF reimport replaces its generated cover but retains a custom cover', () => {
  const old = comic('old','/old'), fresh = comic('fresh','/new')
  old.chapters[0].pages[0].uri = pdf.pdfPageUri('/old/archive.zip', 0)
  old.coverUri = 'file:///old/extract/cover.jpg'; fresh.coverUri = 'file:///new/extract/cover.jpg'
  assert.equal(api.mergeLocalImport(old, fresh, sameOrder()).coverUri, 'file:///new/extract/cover.jpg')
  const custom = comic('old','/old'), newer = comic('fresh','/new')
  custom.chapters[0].pages[0].uri = pdf.pdfPageUri('/old/archive.zip', 0)
  custom.coverUri = 'file:///custom.jpg'; custom.customCoverUri = custom.coverUri
  newer.coverUri = 'file:///new/extract/cover.jpg'
  assert.equal(api.mergeLocalImport(custom, newer, sameOrder()).coverUri, custom.coverUri)
})

test('EPUB reimport updates the automatic cover and keeps a personal cover and page identity', () => {
  const old = comic('old', '/old')
  const fresh = comic('fresh', '/new')
  fresh.localImportOrigin.sourceUris = ['file://book.epub']
  const expectedCover = 'file:///new/cover.png'
  fresh.coverUri = expectedCover
  old.coverUri = old.chapters[0].pages[0].uri
  assert.equal(api.mergeLocalImport(old, structuredClone(fresh), sameOrder()).coverUri, expectedCover)
  old.customCoverUri = 'file:///personal.png'
  old.coverUri = old.customCoverUri
  old.personalNotes = 'Keep this note'
  const merged = api.mergeLocalImport(old, fresh, sameOrder())
  assert.equal(merged.coverUri, old.customCoverUri)
  assert.equal(merged.sourceCoverUri, expectedCover)
  assert.equal(merged.personalNotes, old.personalNotes)
  assert.equal(merged.chapters[0].pages[0].id, old.chapters[0].pages[0].id)
})
test('a changed chapter is not mistaken for the same archive contents', async () => {
  const old = comic('old','/old'), fresh = comic('fresh','/new')
  fresh.chapters[1].pages[0].uri = 'file:///new/changed.jpg'
  assert.deepEqual(await api.matchLocalImportChapters(old, fresh), new Map([[0, 0], [2, 2]]))
})

test('a CBZ reimport keeps the personal cover, enhancement, and notes', () => {
  const old = comic('old', '/old'), fresh = comic('fresh', '/new')
  fresh.localImportOrigin.sourceUris = old.localImportOrigin.sourceUris = ['file://book.cbz']
  old.customCoverUri = old.coverUri = 'file:///personal-cover.png'
  old.sourceCoverUri = old.chapters[0].pages[0].uri
  old.enhancedCoverUri = 'file:///personal-enhanced.png'
  old.personalNotes = 'Keep this note'
  fresh.coverUri = fresh.chapters[0].pages[0].uri
  const merged = api.mergeLocalImport(old, fresh, sameOrder())
  assert.equal(merged.customCoverUri, old.customCoverUri)
  assert.equal(merged.enhancedCoverUri, old.enhancedCoverUri)
  assert.equal(merged.personalNotes, old.personalNotes)
  assert.equal(merged.sourceCoverUri, 'file:///new/one.jpg')
})

test('reimporting a changed archive preserves unchanged chapters even when a new chapter shifts them', async () => {
  const old = comic('old', '/old'), fresh = comic('fresh', '/new')
  const added = structuredClone(fresh.chapters[0])
  added.sourcePath = 'file://book.zip#added'
  added.title = 'new chapter'
  added.pages[0].uri = 'file:///new/added.jpg'
  fresh.chapters[1].pages[0].uri = 'file:///new/replaced.jpg'
  fresh.chapters.unshift(added)
  const merged = api.mergeLocalImport(old, fresh, await api.matchLocalImportChapters(old, fresh))
  assert.equal(merged.chapters[1].pages[0].id, 'old-one-p')
  assert.notEqual(merged.chapters[2].id, 'old-two')
  assert.equal(merged.chapters[3].pages[0].id, 'old-three-p')
  const position = { comicId: old.id, chapterId: 'old-three', pageId: 'old-three-p', pageIndex: 0, totalPages: 1 }
  assert.equal(models.currentComicReadingProgress(merged, position), position)
  assert.equal(models.currentComicReadingProgress(merged, { ...position, chapterId: 'old-two', pageId: 'old-two-p' }), undefined)
})

test('ZIP reimport preserves page IDs when replacing an older extracted copy', async () => {
  const old = comic('old', '/old'), fresh = comic('fresh', '/new')
  for (const chapter of fresh.chapters) {
    const page = chapter.pages[0]
    page.uri = zipPage.comicZipPageUri('/new/archive.zip', page.uri.split('/').pop())
  }
  assert.deepEqual(await api.matchLocalImportChapters(old, fresh), sameOrder())
  const edited = comic('edited', '/old')
  edited.chapters[1].pages[0].uri = 'file:///old/replaced.jpg'
  assert.deepEqual(await api.matchLocalImportChapters(edited, fresh), new Map([[0, 0], [2, 2]]))
  const merged = api.mergeLocalImport(old, fresh, sameOrder())
  assert.deepEqual(merged.chapters.map(chapter => chapter.pages[0].id), ['old-one-p', 'old-two-p', 'old-three-p'])
})

const { execFileSync } = require('node:child_process')
const os = require('node:os')
// HarmonyOS file hash returns uppercase hex, while the ZIP entry digest uses lowercase hex.
const realHash = async file => createHash('sha256').update(await fs.promises.readFile(file)).digest('hex').toUpperCase()
const fileUri = file => 'file://' + file.split('/').map(encodeURIComponent).join('/')
const zipOutput = (command, archive, entry) => execFileSync('python3', ['-c',
  'import sys, zipfile; z = zipfile.ZipFile(sys.argv[1]); ' + command, archive, entry ?? ''], { stdio: ['ignore', 'pipe', 'pipe'] })
const readEntry = (archive, entry) => Uint8Array.from(zipOutput('sys.stdout.buffer.write(z.read(sys.argv[2]))', archive, entry)).buffer
const directZipFiles = new Map()
const zipLocation = archive => {
  const file = directZipFiles.get(archive)
  if (file?.path.endsWith('nonseekable.zip')) throw new Error('Cannot seek ZIP descriptor')
  return file?.path ?? archive
}
const zipNative = {
  listZip: async archive => zipOutput('print("\\n".join(z.namelist()))', zipLocation(archive)).toString().trim().split('\n')
    .map(path => ({ path, size: 1 })),
  readZipEntry: async (archive, entry) => readEntry(zipLocation(archive), entry),
  copyZipEntry: async (archive, entry, limit, target) => fs.promises.writeFile(target, new Uint8Array(readEntry(zipLocation(archive), entry))),
}
const directNodeFiles = {
  OpenMode: { READ_ONLY: 0 },
  mkdir: async (dir, recursive) => fs.promises.mkdir(dir, { recursive }),
  rmdir: async dir => fs.promises.rm(dir, { recursive: true }),
  open: async path => {
    const handle = await fs.promises.open(path, 'r')
    const file = { fd: handle.fd, handle, path }
    directZipFiles.set(file.fd, file)
    return file
  },
  stat: async fd => directZipFiles.get(fd).handle.stat({ bigint: true }),
  close: async file => {
    directZipFiles.delete(file.fd)
    await file.handle.close()
  },
}
const migrationZip = load('import/ComicZipPage', {
  '@kit.CoreFileKit': { fileIo: directNodeFiles },
  '@kit.ArkTS': { util: { TextDecoder: { create: () => new TextDecoder() } } },
  './ImageSortUtils': load('import/ImageSortUtils'),
  './NativeArchiveExtraction': { nativeComicArchive: zipNative },
})
const imageSort = load('import/ImageSortUtils')
const nodeFiles = {
  lstat: async file => fs.promises.lstat(file).then(stat => Object.assign(stat, { ino: BigInt(stat.ino) })).catch(error => {
    if (error.code === 'ENOENT') error.code = 13900002
    throw error
  }),
  copyFile: fs.promises.copyFile,
  rename: fs.promises.rename,
  listFile: async file => fs.promises.readdir(file),
  readText: async file => fs.promises.readFile(file, 'utf8'),
  mkdir: async (file, recursive) => fs.promises.mkdir(file, { recursive }),
  rmdir: async file => fs.promises.rm(file, { recursive: true }),
  unlink: fs.promises.unlink,
  open: async file => ({ fd: await fs.promises.open(file, 'r+') }),
  close: async file => file.fd.close(),
  fsync: async fd => fd.sync(),
  OpenMode: { READ_WRITE: 2 },
}
const realImports = load('import/LocalImportCommitService', {
  '@kit.CoreFileKit': { hash: { hash: realHash } },
  '@kit.CryptoArchitectureKit': cryptoKit,
  '@kit.ArkTS': { util: { generateRandomUUID: randomUUID } },
  '../model/ComicModels': models,
  '../model/BackupRestoreActivity': load('model/BackupRestoreActivity'),
  '../model/LibraryPersistence': {},
  './PdfPageService': pdf,
  './ComicZipPage': migrationZip,
  './ImageSortUtils': imageSort,
})
const archiveModel = load('import/ArchiveImportService', {
  '@kit.ArkTS': { util: { generateRandomUUID: randomUUID } },
  '../model/ComicModels': models, './ImageSortUtils': imageSort, './ComicZipPage': migrationZip,
})

test('ZIP and CBZ imports order the actual reader pages by directory and page numbers', () => {
  const entries = ['卷10/1.jpg', '卷2/11.jpg', '卷2/10.jpg', '卷2/1.jpg', '卷2/9.jpg', '卷2/2.jpg']
    .map(path => ({ path }))
  for (const archivePath of ['/books/a.zip', '/books/b.cbz']) {
    const { comic } = archiveModel.buildComicFromArchive({ archivePath, entries, zipPageArchive: archivePath })
    const pages = comic.chapters[0].pages
    assert.deepEqual(pages.map(page => migrationZip.parseComicZipPage(page.uri).entry),
      ['卷2/1.jpg', '卷2/2.jpg', '卷2/9.jpg', '卷2/10.jpg', '卷2/11.jpg', '卷10/1.jpg'])
    assert.equal(comic.coverUri, pages[0].uri)
  }
})

const archiveExtraction = load('import/ArchiveExtractionService', {
  '@kit.ArkTS': { taskpool: { execute: async (build, request) => build(request) } },
  '@kit.CoreFileKit': { fileIo: nodeFiles },
  '../model/ComicModels': models,
  './NativeArchiveExtraction': { nativeComicArchive: zipNative },
  './ComicZipPage': migrationZip,
  './EpubArchiveReader': {},
  './PdfPageService': pdf,
  '../model/LocalLibraryMetadataService': { parseLocalLibrarySidecarMetadata: () => ({ status: 'missing' }) },
  './ArchiveImportWorker': load('import/ArchiveImportWorker', {
    './ArchiveImportService': archiveModel, './NativeArchiveExtraction': { nativeComicArchive: zipNative },
    '../model/ComicModels': models, './ImageSortUtils': imageSort,
    './ArchiveImageChapters': load('import/ArchiveImageChapters', {
      './ImageSortUtils': imageSort,
      '../model/LocalLibraryFolderContract': { scanLocalLibraryFolderEntries: () => ({ series: [] }) },
    }),
  }),
  './ImageSortUtils': imageSort,
})

test('a ZIP with explicit chapter folders retains its cover and natural page identity after grouping', async t => {
  const dir = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'koma-group-'))
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }))
  const pack = path.join(dir, 'archive.zip')
  execFileSync('python3', ['-c', [
    'import sys, zipfile',
    'with zipfile.ZipFile(sys.argv[1], "w") as archive:',
    '    for path in sys.argv[2:]: archive.writestr(path, path)',
  ].join('\n'), pack, 'Chapter 10/1.jpg', 'Chapter 2/10.jpg', 'cover.jpg', 'Chapter 2/2.jpg', '../outside.jpg'])
  const request = { archivePath: pack, sandboxZipPath: pack, extractionDir: path.join(dir, 'extract'),
    cleanOutputDir: false, comicId: 'book' }
  const { comic } = (await archiveExtraction.extractArchive(request)).importResult
  assert.deepEqual(comic.chapters.map(chapter => chapter.title), ['Chapter 2', 'Chapter 10'])
  assert.equal(migrationZip.parseComicZipPage(comic.coverUri).entry, 'cover.jpg')
  assert.equal(comic.pageCount, 3)
  assert.deepEqual(comic.chapters.flatMap(chapter => chapter.pages.map(p => [p.id, p.fileName])), [
    ['book-chapter-1-page-1', '2.jpg'], ['book-chapter-1-page-2', '10.jpg'], ['book-chapter-2-page-1', '1.jpg'],
  ])
  const flat = await archiveExtraction.extractArchive({ ...request, expandNestedArchives: false })
  assert.equal(flat.importResult.comic.chapters.length, 1)
  assert.equal(flat.importResult.comic.pageCount, 4)
})

test('folder ZIP opens without a copy, preserves nested pages, and releases the session', async t => {
  const { context, source } = legacyFixture(t)
  const copies = []
  const folders = load('import/LocalFolderArchiveReader', {
    '@kit.ArkTS': { util: { generateRandomUUID: randomUUID } }, '@kit.BasicServicesKit': {},
    '@kit.CoreFileKit': { fileIo: directNodeFiles }, './ArchiveExtractionService': archiveExtraction,
    './LocalImportCoordinator': { copyPickedArchiveUriToSandbox: async (from, to) => {
      copies.push(from)
      await fs.promises.copyFile(from, to)
    } }, './ComicZipPage': migrationZip, './ImageSortUtils': imageSort,
  })
  const opened = await folders.openLocalFolderArchive(context.cacheDir, source)
  assert.deepEqual(copies, [])
  assert.equal(fs.existsSync(path.join(opened.rootDir, 'archive.zip')), false)
  assert.equal(opened.bookmarks.length, 2)
  const pages = opened.pages.map(page => migrationZip.parseComicZipPage(page.uri))
  const readPages = pages => Promise.all(pages.map(async page => Buffer.from(await migrationZip.readComicZipPage(page)).toString()))
  const directPages = await readPages(pages)
  assert.deepEqual(directPages, ['cover', 'chapter-one', 'chapter-two'])
  assert.equal(directZipFiles.size, 0)
  const uncachedPage = pages.find(page => page.archive.startsWith('folder-session:'))
  const fallback = path.join(context.cacheDir, 'nonseekable.zip')
  await fs.promises.copyFile(source, fallback)
  const copied = await folders.openLocalFolderArchive(context.cacheDir, fallback)
  assert.deepEqual(copies, [fallback])
  assert.ok(fs.existsSync(path.join(copied.rootDir, 'archive.zip')))
  assert.deepEqual(await readPages(copied.pages.map(page => migrationZip.parseComicZipPage(page.uri))), directPages)
  await folders.removeLocalFolderArchive(copied.rootDir)
  await fs.promises.appendFile(source, 'change')
  await assert.rejects(migrationZip.readComicZipPage(uncachedPage), /changed during reading/)
  await folders.removeLocalFolderArchive(opened.rootDir)
  await assert.rejects(migrationZip.readComicZipPage(uncachedPage), /session is closed/)
  assert.equal(directZipFiles.size, 0)
  assert.equal(fs.existsSync(opened.rootDir), false)
})
const migration = load('import/LegacyZipImportMigration', {
  '@kit.ArkTS': {}, '../model/LibraryRdbStorage': {}, '../model/UserDataDatabase': {},
  '@kit.CoreFileKit': { fileIo: nodeFiles, hash: { hash: realHash }, statfs: { getFreeSize: async () => Infinity } },
  '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { exception: (_tag, code, error) => diagnostic.push([code, error.message]) } },
  '../model/AppFileTextPersistence': { writeAppTextFile: fs.writeFileSync },
  '../model/BackupRestoreActivity': load('model/BackupRestoreActivity'),
  '../model/ComicModels': models,
  '../model/KomaContentStorage': { komaContentStorageBase: context => context.publicDir },
  '../model/OfflineDownloadStore': { createOfflineDownloadStableHash: value => createHash('sha256').update(value).digest('hex') },
  '../model/LocalLibraryFolderContract': { localLibraryFolderRootUriFromComic: comic => comic.folderRoot },
  './ArchiveExtractionService': archiveExtraction,
  './ComicZipPage': migrationZip,
  './LocalImportCoordinator': {
    createManagedImportPaths(filesDir) {
      const rootDir = path.join(filesDir, 'import', 'v1-' + randomUUID())
      return { rootDir, archiveZipPath: path.join(rootDir, 'archive.zip'), extractionDir: path.join(rootDir, 'extract') }
    },
    async createManagedImportRoot(filesDir, rootDir) {
      await fs.promises.mkdir(path.join(filesDir, 'import'), { recursive: true })
      await fs.promises.mkdir(rootDir)
    },
  },
  './LocalImportCommitService': realImports,
  './PdfPageService': pdf,
})
const diagnostic = []

function legacyFixture(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-zip-upgrade-'))
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }))
  const context = { filesDir: path.join(dir, 'files'), cacheDir: path.join(dir, 'cache'), publicDir: path.join(dir, 'Download/Koma') }
  fs.mkdirSync(context.filesDir)
  fs.mkdirSync(context.cacheDir)
  const oldRoot = path.join(context.publicDir, 'import', 'v1-' + randomUUID())
  const extracted = path.join(oldRoot, 'extract')
  const child = path.join(oldRoot, 'extract.chapters/0/extract')
  fs.mkdirSync(extracted, { recursive: true })
  fs.mkdirSync(child, { recursive: true })
  const source = path.join(dir, '用户的原包.zip')
  const outerPage = path.join(extracted, '第 1 页.jpg')
  const childPage = path.join(child, '第 2 页.jpg')
  const cover = path.join(extracted, 'cover.jpg')
  execFileSync('python3', ['-c', [
    'import io, pathlib, sys, zipfile',
    'archive, outer, child, cover = map(pathlib.Path, sys.argv[1:])',
    'inner = io.BytesIO()',
    'with zipfile.ZipFile(inner, "w", zipfile.ZIP_DEFLATED) as nested: nested.writestr(child.name, b"chapter-two")',
    'with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as book:',
    '    book.writestr(outer.name, b"chapter-one")',
    '    book.writestr(cover.name, b"cover")',
    '    book.writestr("第二章.cbz", inner.getvalue())',
    'outer.write_bytes(b"chapter-one")',
    'child.write_bytes(b"chapter-two")',
    'cover.write_bytes(b"cover")',
  ].join('\n'), source, outerPage, childPage, cover])
  const originalBytes = fs.readFileSync(source)
  fs.copyFileSync(source, path.join(oldRoot, 'archive.zip'))
  const old = comic('old-book', extracted)
  // Keep an intentionally persisted order which differs from a fresh import.
  old.sourcePath = fileUri(source)
  old.localImportOrigin.sourceUris = [old.sourcePath]
  old.chapters = old.chapters.slice(0, 2)
  old.chapters[0].sourcePath = old.sourcePath + '#第二章.cbz'
  old.chapters[0].pages[0].uri = fileUri(childPage)
  old.chapters[1].sourcePath = old.sourcePath
  old.chapters[1].pages[0].uri = fileUri(outerPage)
  old.coverUri = fileUri(cover)
  old.personalNotes = 'Keep note'
  old.categoryIds = ['library-category']
  const works = new Map([[old.id, old]])
  const library = {
    getComic: id => works.get(id),
    upsertComic: value => works.set(value.id, value),
    listComicSummaries: () => [...works.values()],
    listComicSummariesByKind: kinds => [...works.values()].filter(comic => kinds.includes(comic.sourceKind)),
  }
  const storage = { value: old, fail: false, databaseForEdits: () => undefined, persistExistingWorks([value]) {
    if (this.fail) throw new Error('write failed')
    this.value = structuredClone(value)
  } }
  const make = () => new migration.LegacyZipImportMigration(library, storage,
    new realImports.LocalImportCommitService(library, storage))
  return { context, oldRoot, source, originalBytes, old, outerPage, works, storage, make }
}

test('upgrade restores nested ZIP pages and the cover in place in the catalog, then clears only old app files', async t => {
  const fixture = legacyFixture(t)
  const { context, oldRoot, source, originalBytes, old, storage, make } = fixture
  fs.writeFileSync(path.join(oldRoot, 'user-note.txt'), 'Keep this file')
  let allowCleanup = true
  diagnostic.length = 0
  await make().run(context, () => allowCleanup, () => { allowCleanup = false })
  assert.equal(fs.existsSync(path.join(oldRoot, 'extract')), true)
  assert.deepEqual(storage.value.chapters.map(ch => [ch.id, ch.pages[0].id]),
    old.chapters.map(ch => [ch.id, ch.pages[0].id]), JSON.stringify(diagnostic))
  assert.equal(storage.value.personalNotes, old.personalNotes)
  assert.deepEqual(storage.value.categoryIds, old.categoryIds)
  const zip = uri => migrationZip.parseComicZipPage(uri)
  const newCover = zip(storage.value.coverUri)
  assert.ok(newCover.archive.startsWith(context.filesDir + '/import/'), JSON.stringify(diagnostic))
  assert.deepEqual(fs.readFileSync(newCover.archive), originalBytes)
  assert.equal(Buffer.from(readEntry(newCover.archive, newCover.entry)).toString(), 'cover')
  assert.deepEqual(storage.value.chapters.map(ch => {
    const { archive, entry } = zip(ch.pages[0].uri)
    return Buffer.from(readEntry(archive, entry)).toString()
  }), ['chapter-two', 'chapter-one'])
  // Reload only the durable catalog, as on a new process after publication.
  fixture.works.set(old.id, structuredClone(storage.value))
  await make().run(context, () => true, () => assert.fail('The already migrated catalog must not be written again'))
  assert.deepEqual(fs.readdirSync(oldRoot), ['user-note.txt'])
  assert.deepEqual(fs.readFileSync(source), originalBytes)
})

test('background preparation leaves live references readable and the next owner adopts the verified archive', async t => {
  const { context, oldRoot, old, outerPage, originalBytes, storage, make } = legacyFixture(t)
  assert.equal(await make().run(context, () => true, () => assert.fail('The live catalog still owns the work'),
    context.publicDir, () => true), false)
  assert.equal(storage.value, old)
  assert.ok(fs.existsSync(outerPage))
  const stage = path.join(context.cacheDir, 'archive-upgrade')
  const [name] = fs.readdirSync(stage)
  assert.deepEqual(fs.readFileSync(path.join(stage, name)), originalBytes)

  assert.equal(await make().run(context, () => true, () => {}), true)
  assert.deepEqual(fs.readdirSync(stage), [])
  assert.equal(fs.existsSync(oldRoot), false)
  assert.deepEqual(storage.value.chapters.map(ch => [ch.id, ch.pages[0].id]),
    old.chapters.map(ch => [ch.id, ch.pages[0].id]))
})

test('missing archives, failed persistence and mismatched pages leave the readable old import intact', async t => {
  const { context, oldRoot, outerPage, old, storage, make } = legacyFixture(t)
  const idle = () => true
  const retained = path.join(oldRoot, 'archive.zip')
  const bytes = fs.readFileSync(retained)
  fs.unlinkSync(retained)
  await make().run(context, idle, () => assert.fail('A missing original must not publish'))
  assert.equal(storage.value, old)
  assert.ok(fs.existsSync(outerPage))
  fs.writeFileSync(retained, bytes)
  storage.fail = true
  await make().run(context, idle, () => assert.fail('A failed commit must not publish'))
  assert.equal(storage.value, old)
  assert.ok(fs.existsSync(outerPage))
  storage.fail = false
  fs.writeFileSync(outerPage, 'changed page')
  await make().run(context, idle, () => assert.fail('A content mismatch must not publish'))
  assert.equal(fs.readFileSync(outerPage, 'utf8'), 'changed page')
  assert.deepEqual(fs.readdirSync(path.join(context.filesDir, 'import')), [])
  fs.writeFileSync(outerPage, 'chapter-one')
  await make().run(context, idle, () => {})
  assert.notEqual(storage.value, old, JSON.stringify(diagnostic))
  assert.equal(fs.existsSync(oldRoot), false)
})
