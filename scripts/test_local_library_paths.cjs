const assert = require('node:assert/strict')
const { randomUUID } = require('node:crypto')
const test = require('node:test')
const fs = require('node:fs')
const path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.resolve(__dirname, '../entry/src/main/ets')
function load(file, ports = {}) {
  const source = fs.readFileSync(path.join(root, file + '.ets'), 'utf8')
  const js = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText
  const exports = {}
  new Function('require', 'exports', js)(name => {
    if (!Object.hasOwn(ports, name)) throw new Error('Unexpected import: ' + name)
    return ports[name]
  }, exports)
  return exports
}
const sort = load('import/ImageSortUtils')
const metadata = load('model/LocalLibraryMetadataService', { '../import/ImageSortUtils': sort })
const models = load('model/ComicModels')
const folder = load('model/LocalLibraryFolderContract', {
  '@kit.ArkTS': { util: { generateRandomUUID: randomUUID } }, '../import/ImageSortUtils': sort,
  './ComicModels': models, './LocalLibraryMetadataService': metadata,
})
const archives = load('import/ArchiveImageChapters', {
  '../model/LocalLibraryFolderContract': folder, './ImageSortUtils': sort,
})
const folderBookmarks = load('import/ComicArchiveFolderBookmarks', {
  './ArchiveImageChapters': archives,
})
const folderArchive = load('import/LocalFolderArchiveReader', {
  '@kit.ArkTS': { util: {} }, '@kit.BasicServicesKit': {}, '@kit.CoreFileKit': {},
  './ArchiveExtractionService': {}, './LocalImportCoordinator': {}, './ComicZipPage': {}, './ImageSortUtils': sort,
})
test('the normal folder scan enumerates individual directories and keeps escaped paths and metadata', async t => {
  const os = require('node:os')
  const { fileURLToPath, pathToFileURL } = require('node:url')
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-folder-list-'))
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }))
  const dirs = ['A: Story/Chapter 1', 'A: Story/Chapter 2']
  for (const dir of dirs) {
    fs.mkdirSync(path.join(directory, dir), { recursive: true })
    fs.writeFileSync(path.join(directory, dir, '2.jpg'), 'page two')
    fs.writeFileSync(path.join(directory, dir, '1.jpg'), 'page one')
  }
  fs.symlinkSync(directory, path.join(directory, 'A: Story/loop'))
  fs.writeFileSync(path.join(directory, 'A: Story/ComicInfo.xml'), '<ComicInfo><Writer>Alice</Writer></ComicInfo>')
  const listed = []
  const { discoverLocalLibraryFolder } = load('import/LocalLibraryFolderDiscovery', {
    '@kit.CoreFileKit': {
      fileIo: {
        listFile: async (current, options) => {
          assert.equal(options.recursion, false)
          listed.push(path.relative(directory, current))
          return fs.promises.readdir(current)
        },
        stat: uri => fs.promises.stat(fileURLToPath(uri)),
        lstat: uri => fs.promises.lstat(fileURLToPath(uri)),
        readText: uri => fs.promises.readFile(fileURLToPath(uri), 'utf8'),
      },
      fileUri: { FileUri: class { constructor(uri) { this.path = fileURLToPath(uri) } } },
    },
    '../model/LocalLibraryFolderContract': folder,
    './ImageSortUtils': sort,
  })
  const result = await discoverLocalLibraryFolder(pathToFileURL(directory).href, 'Root')
  assert.deepEqual(listed.sort(), ['', 'A: Story', ...dirs])
  assert.deepEqual(result.series[0].chapters.map(chapter => chapter.pages.map(page => path.basename(page.relativePath))),
    [['1.jpg', '2.jpg'], ['1.jpg', '2.jpg']])
  assert.deepEqual(result.series[0].sidecarMetadata.authors, ['Alice'])
})
test('ordinary colon filenames scan and resolve to encoded local folder paths', () => {
  const original = 'A: Series/Chapter: Start/page: 01.jpg'
  const scan = folder.scanLocalLibraryFolderEntries([{ relativePath: original, kind: 'file' }])
  assert.equal(scan.rejectedEntries.length, 0)
  assert.equal(scan.series.length, 1)
  assert.equal(scan.series[0].chapters[0].pages[0].relativePath, original)
  assert.equal(folder.localLibraryFolderUri('file://picked/root', original),
    'file://picked/root/A%3A%20Series/Chapter%3A%20Start/page%3A%2001.jpg')
  assert.equal(metadata.validateLocalLibraryCoverOverridePath('covers/cover: front.jpg'), 'covers/cover: front.jpg')
  for (const bad of ['../outside.jpg', '/absolute.jpg', 'C:/outside.jpg', 'series/../outside.jpg']) {
    assert.throws(() => folder.normalizeLocalLibraryRelativePath(bad))
    assert.throws(() => metadata.validateLocalLibraryCoverOverridePath(bad))
  }
})

test('HEIC and HEIF pages remain available in archives and local folders', () => {
  const pages = ['Series/Chapter/002.HEIF', 'Series/Chapter/001.heic']
  assert.deepEqual(sort.sortImageEntryPaths(pages), [pages[1], pages[0]])
  const scan = folder.scanLocalLibraryFolderEntries(pages.map(relativePath => ({ relativePath, kind: 'file' })))
  assert.deepEqual(scan.series[0].chapters[0].pages.map(page => page.relativePath), [pages[1], pages[0]])
})

test('ComicInfo retains the series description and tags along with the author', () => {
  const result = metadata.parseLocalLibrarySidecarMetadata('<ComicInfo><Writer>Alice</Writer>' +
    '<Summary>A &amp; B</Summary><Tags>Comedy, 中文，Adventure</Tags></ComicInfo>')
  assert.equal(result.status, 'ok')
  assert.deepEqual(result.metadata.authors, ['Alice'])
  assert.equal(result.metadata.description, 'A & B')
  assert.deepEqual(result.metadata.tags, ['Comedy', '中文', 'Adventure'])
})

test('local archive authors fall back to the original filename without overriding metadata', () => {
  const sourceKind = models.ComicSourceKind.LOCAL_ARCHIVE
  const imported = (name, author) => ({
    sourceKind, title: 'Edited title', sourcePath: '/private/imported-id.zip', author,
    localImportOrigin: { kind: 'archive', sourceUris: [`file://docs/${encodeURIComponent(name)}`] },
  })
  assert.equal(models.comicDisplayAuthor(imported('[サークル(作者)] 漫画 10.zip')), '作者')
  assert.equal(models.comicDisplayAuthor(imported('[うゐしろ] 原标题! .zip')), 'うゐしろ')
  assert.equal(models.comicDisplayAuthor(imported('[社团(作者)] 漫画.zip', 'ComicInfo Author')), 'ComicInfo Author')
  assert.equal(models.comicDisplayAuthor(imported('[作者] 损坏\ufffd.zip')), undefined)
  assert.equal(models.comicDisplayAuthor(imported('普通漫画.zip')), undefined)
  assert.equal(models.comicDisplayAuthor({
    sourceKind: models.ComicSourceKind.LOCAL_FOLDER,
    sourcePath: '/storage/books/［社团（作者）］ 作品.cbz',
  }), '作者')
})

test('unopened folder archives retain reading progress while their page catalog is deferred', () => {
  const scan = folder.scanLocalLibraryFolderEntries([{ relativePath: 'Series/Chapter 1.cbz', kind: 'file' }])
  const comic = folder.buildComicFromLocalLibraryFolderSeries(scan.series[0], { rootUri: 'file://picked/root' })
  const progress = { comicId: comic.id, chapterId: comic.chapters[0].id, pageId: 'saved-page',
    pageIndex: 5, totalPages: 20, progressRatio: 0.3, completed: false, updatedAt: 1 }
  assert.deepEqual(models.currentComicReadingProgress(comic, progress), progress)
})

test('folder discovery recognizes the same archive formats the reader opens', () => {
  const formats = ['cbz', 'zip', 'cbr', 'rar', 'cb7', '7z', 'cbt', 'tar', 'epub', 'pdf']
  const scan = folder.scanLocalLibraryFolderEntries(formats.map((ext, i) => ({
    relativePath: `Series/Chapter ${i + 1}.${ext}`, kind: 'file',
  })))
  assert.equal(scan.series.length, 1)
  assert.equal(scan.series[0].chapters.length, formats.length)
  const comic = folder.buildComicFromLocalLibraryFolderSeries(scan.series[0], { rootUri: 'file://picked/root' })
  assert.ok(comic.chapters.every(models.isDeferredFolderArchiveChapter))
})

test('reimport keeps distinct root archives with and without a space before the extension', () => {
  const rootUri = 'file://picked/root'
  const entries = ['同一作品.zip', '同一作品 .zip'].map(relativePath => ({ relativePath, kind: 'file' }))
  const scan = () => folder.scanLocalLibraryFolderEntries(entries)
  const first = folder.bindLocalLibraryFolderScanIdentity(scan(), rootUri, [])
  const stored = first.series.map(series => folder.buildComicFromLocalLibraryFolderSeries(series, { rootUri }))
  assert.equal(new Set(stored.map(comic => comic.id)).size, 2)
  assert.deepEqual(folder.localLibraryFolderRootUrisFromComics(stored), [rootUri])
  const repeated = folder.bindLocalLibraryFolderScanIdentity(scan(), rootUri, stored)
  assert.deepEqual(repeated.series.map(series => [series.id, series.chapters[0].id]),
    first.series.map(series => [series.id, series.chapters[0].id]))
})

test('folder archives keep the generated cover through an unsuccessful rescan of the same chapter', () => {
  const rootUri = 'file://picked/root'
  for (const [extension, coverDirectory] of [['pdf', 'folder-pdf-covers'],
    ['ZIP', 'folder-zip-covers'], ['cbz', 'folder-zip-covers']]) {
    const archive = `Series/01.${extension}`
    const coverUri = `file:///sandbox/${coverDirectory}/` + 'a'.repeat(64) + '.jpg'
    const entries = [{ kind: 'file', relativePath: archive }]
    const first = folder.scanLocalLibraryFolderEntries(entries)
    assert.equal(folder.folderArchiveCoverChapter(first.series[0]).relativePath, archive)
    first.series[0].archiveCoverUri = coverUri
    const work = folder.buildComicFromLocalLibraryFolderSeries(first.series[0], { rootUri })
    const retry = folder.bindLocalLibraryFolderScanIdentity(folder.scanLocalLibraryFolderEntries(entries), rootUri, [work])
    const rescanned = folder.buildComicFromLocalLibraryFolderSeries(retry.series[0], { rootUri })
    assert.equal(rescanned.coverUri, coverUri)
    assert.equal(rescanned.chapters[0].id, work.chapters[0].id)
  }
  const mixed = folder.scanLocalLibraryFolderEntries(['00.cbz', '01.pdf', '02.epub']
    .map(name => ({ kind: 'file', relativePath: `Series/${name}` })))
  assert.equal(folder.folderArchiveCoverChapter(mixed.series[0]).relativePath, 'Series/02.epub')
})

test('EPUB cover declarations do not insert auxiliary cover pages into reading order', () => {
  function element(name, attributes, children = []) {
    return { _name: name, _attributes: attributes, _elements: children }
  }
  const document = element('package', {}, [
    element('metadata', {}, [element('meta', { name: 'cover', content: 'legacy' })]),
    element('manifest', {}, [
      element('item', { id: 'modern', href: '../art/front%20page.png', 'media-type': 'image/png',
        properties: 'cover-image scripted' }),
      element('item', { id: 'legacy', href: 'legacy.png', 'media-type': 'image/png' }),
      element('item', { id: 'body', href: 'body.xhtml', 'media-type': 'application/xhtml+xml' }),
    ]),
    element('spine', {}, [element('itemref', { idref: 'modern', linear: 'no' }), element('itemref', { idref: 'body' })]),
    element('guide', {}, [element('reference', { type: 'cover', href: 'art.xhtml#cover' })]),
  ])
  const parser = load('import/EpubReadingOrder', {
    '@kit.ArkTS': { convertxml: { ConvertXML: class { fastConvertToJSObject() { return document } } } },
    '@kit.CoreFileKit': {}, './ImageSortUtils': sort,
  })
  const result = parser.parseEpubPackage('', 'OEBPS/package.opf')
  assert.deepEqual(result.covers.map(entry => entry.path), ['art/front page.png', 'OEBPS/legacy.png', 'OEBPS/art.xhtml'])
  assert.deepEqual(result.readingOrder.map(entry => entry.path), ['OEBPS/body.xhtml'])
})

test('nested archive chapters retain page order and expose exact reader offsets', () => {
  const pages = ids => ids.map(id => ({ id }))
  const opened = folderArchive.flattenFolderArchiveChapters([
    { title: '第1话', pages: pages(['a1', 'a2']) },
    { title: '第2话', pages: pages(['b1', 'b2', 'b3']) },
    { title: '第3话', pages: pages(['c1']) },
  ])
  assert.deepEqual(opened.pages.map(page => page.id), ['a1', 'a2', 'b1', 'b2', 'b3', 'c1'])
  assert.deepEqual(opened.bookmarks, [
    { title: '第1话', pageIndex: 0 }, { title: '第2话', pageIndex: 2 }, { title: '第3话', pageIndex: 5 },
  ])
  assert.deepEqual(folderArchive.flattenFolderArchiveChapters([{ title: 'One', pages: pages(['1']) }]).bookmarks, [])
})

test('image archive splits explicit chapter folders but leaves ambiguous folders together', () => {
  assert.deepEqual(archives.archiveImageChapters([
    'book/cover.jpg', 'book/第1话/001.jpg', 'book/第1话/002.jpg', 'book/第2话/001.jpg',
  ]), [
    { title: '第1话', paths: ['book/第1话/001.jpg', 'book/第1话/002.jpg'] },
    { title: '第2话', paths: ['book/第2话/001.jpg'] },
  ])
  assert.deepEqual(archives.archiveImageChapters(['book/images/001.jpg', 'book/extras/002.jpg']), [])
  assert.deepEqual(archives.archiveImageChapters(['book/images/001.jpg', 'book/images/002.jpg']), [])
  const nested = ['book/chapter-1/images/001.jpg', 'book/chapter-1/images/002.jpg', 'book/chapter-2/img/001.jpg']
  assert.deepEqual(archives.archiveImageChapters(nested), [
    { title: 'chapter-1', paths: nested.slice(0, 2) }, { title: 'chapter-2', paths: nested.slice(2) },
  ])
  assert.deepEqual(folderBookmarks.comicArchiveFolderBookmarks('/extract', nested.map(p => `file:///extract/${p}`)), [
    { title: 'chapter-1', pageIndex: 0 }, { title: 'chapter-2', pageIndex: 2 },
  ])
})
