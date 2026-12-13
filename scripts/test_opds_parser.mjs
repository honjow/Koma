import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { resolve } from 'node:path'

const root = resolve(import.meta.dirname, '..')
const modelPath = resolve(root, 'entry/src/main/ets/remote/OpdsModels.ets')
const parserPath = resolve(root, 'entry/src/main/ets/remote/OpdsParser.ets')
const opds1FixturePath = resolve(root, 'tools/opds-parser-spike/fixtures/opds1-private-shelf.xml')
const opds2FixturePath = resolve(root, 'tools/opds-parser-spike/fixtures/opds2-private-shelf.json')

const modelSource = readFileSync(modelPath, 'utf8')
const parserSource = readFileSync(parserPath, 'utf8')
const opds1Fixture = readFileSync(opds1FixturePath, 'utf8')
const opds2Fixture = readFileSync(opds2FixturePath, 'utf8')

// Exercise the shipped ArkTS parser, including its URL rules and format checks.
// A JS copy of the parser used to keep passing when the app parsed covers as pages.
const require = createRequire(import.meta.url)
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ??
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

function compile(source, dependencies = {}) {
  const js = ts.transpileModule(source, { compilerOptions: { target: ts.ScriptTarget.ES2020,
    module: ts.ModuleKind.CommonJS } }).outputText
  const exports = {}
  new Function('require', 'exports', js)(name => {
    assert.ok(Object.hasOwn(dependencies, name), 'Unexpected parser dependency ' + name)
    return dependencies[name]
  }, exports)
  return exports
}

const models = compile(modelSource)
const privateRequest = compile(readFileSync(resolve(root, 'entry/src/main/ets/remote/PrivateLibraryRequest.ets'), 'utf8'))
const { OpdsLinkKind, OpdsAcquisitionStatus } = models
const {
  parseOpds1Catalog, parseOpds2Catalog, parseOpdsCatalog, opdsCover, opdsReadingPages,
  mapOpdsPublicationToAcquisitions, mapOpdsPublicationToImages, isSupportedOpdsAcquisition,
  classifyOpdsLink, OpdsClient, parseOpdsPublicationImages,
} = compile(parserSource, {
  './OpdsModels': models,
  './PrivateLibraryRequest': privateRequest,
})
const history = compile(readFileSync(resolve(root, 'entry/src/main/ets/model/RemoteReaderSession.ets'), 'utf8'), {
  '../remote/PrivateLibraryRequest': privateRequest,
  '@kit.ArkTS': { url: { URL: { parseURL: value => new URL(value) } } },
  '../Sha256': {},
})

const originalFetch = globalThis.fetch
globalThis.fetch = async () => {
  throw new Error('Real network fetch is forbidden in OPDS parser tests')
}

try {
  const opds1 = parseOpds1Catalog(opds1Fixture, 'https://library.invalid/opds/root.xml')
  assert.equal(opds1.version, 'opds1')
  assert.equal(opds1.title, 'Private OPDS 1 Shelf')
  assert.equal(opds1.links.length, 1)
  assert.equal(opds1.links[0].kind, OpdsLinkKind.SELF)
  assert.equal(opds1.navigation.length, 1)
  assert.equal(opds1.navigation[0].href, 'https://library.invalid/series/a.xml')
  assert.equal(opds1.publications.length, 2)
  assert.equal(opds1.publications[0].title, 'Series A Vol. 1')
  assert.equal(opds1.publications[0].author, 'Creator One')
  assert.equal(opds1.publications[0].thumbnailLinks[0].href, 'https://library.invalid/opds/covers/vol1-thumb.jpg')
  assert.deepEqual(opds1.publications[0].acquisitionLinks.map((link) => link.href), ['https://library.invalid/opds/files/vol1.cbz'])
  assert.equal(opds1.publications[0].unsupportedLinks.length, 2)
  assert.equal(opds1.publications[0].unsupportedLinks.find((link) => link.href.endsWith('vol1.epub')).acquisitionStatus, OpdsAcquisitionStatus.UNSUPPORTED_TYPE)
  assert.equal(opds1.publications[0].unsupportedLinks.find((link) => link.href.includes('store.invalid')).acquisitionStatus, OpdsAcquisitionStatus.UNSUPPORTED_FLOW)
  assert.equal(opds1.publications[1].acquisitionLinks[0].href, 'https://library.invalid/downloads/archive.zip?token=fixture')
  assert.deepEqual(mapOpdsPublicationToAcquisitions(opds1.publications[0]).map((item) => item.status), [
    OpdsAcquisitionStatus.SUPPORTED,
    OpdsAcquisitionStatus.UNSUPPORTED_TYPE,
    OpdsAcquisitionStatus.UNSUPPORTED_FLOW,
  ])
  assert.deepEqual(mapOpdsPublicationToImages(opds1.publications[0]).map((item) => item.isThumbnail), [false, true])

  const opds2 = parseOpds2Catalog(opds2Fixture, 'https://library.invalid/opds2/root.json')
  assert.equal(opds2.version, 'opds2')
  assert.equal(opds2.title, 'Private OPDS 2 Shelf')
  assert.deepEqual(opds2.links.map((link) => link.kind), [OpdsLinkKind.SELF, OpdsLinkKind.NEXT])
  assert.equal(opds2.navigation[0].href, 'https://library.invalid/opds2/recent.json')
  assert.equal(opds2.navigation[1].href, 'https://library.invalid/opds2/grouped.json')
  assert.equal(opds2.publications.length, 3)
  assert.equal(opds2.publications[0].author, 'Creator Two')
  assert.equal(opds2.publications[0].acquisitionLinks[0].href, 'https://library.invalid/files/json-volume.zip')
  assert.equal(opds2.publications[0].unsupportedLinks[0].acquisitionStatus, OpdsAcquisitionStatus.UNSUPPORTED_FLOW)
  assert.equal(opds2.publications[0].imageLinks[0].href, 'https://library.invalid/covers/json-volume.jpg')
  assert.equal(opds2.publications[0].thumbnailLinks[0].href, 'https://library.invalid/covers/json-volume-thumb.jpg')
  assert.equal(opds2.publications[1].acquisitionLinks.length, 0)
  assert.equal(opds2.publications[1].unsupportedLinks[0].acquisitionStatus, OpdsAcquisitionStatus.UNSUPPORTED_TYPE)
  assert.equal(opds2.groups.length, 1)
  assert.equal(opds2.groups[0].title, 'Grouped Shelf')
  assert.equal(opds2.groups[0].publications[0].acquisitionLinks[0].href, 'https://library.invalid/files/grouped.cbz')

  assert.equal(isSupportedOpdsAcquisition('application/octet-stream', '/books/private.cbz'), true)
  assert.equal(isSupportedOpdsAcquisition('application/vnd.comicbook+zip', '/books/private.bin'), true)
  assert.equal(isSupportedOpdsAcquisition('application/pdf', '/books/private.pdf'), false)
  assert.equal(classifyOpdsLink('http://opds-spec.org/acquisition/subscribe', 'text/html', '/sub'), OpdsLinkKind.UNSUPPORTED)

  // Komga advertises cover and thumbnail beside a zero-based OPDS-PSE stream.
  // Without that stream, neither piece of artwork is a readable page.
  assert.equal(opdsCover(opds1.publications[0]), 'https://library.invalid/opds/covers/vol1-thumb.jpg')
  assert.deepEqual(opdsReadingPages(opds1.publications[0]), [])
  const endpoint = 'https://library.invalid/subpath/opds/list'
  const artwork = { href: 'cover.jpg', rel: 'http://opds-spec.org/image', type: 'image/jpeg' }
  const resources = parseOpdsPublicationImages(JSON.stringify({ resources: [artwork, '001.jpg'] }), endpoint)
  assert.deepEqual(resources.map(page => page.href), ['https://library.invalid/subpath/opds/001.jpg'])
  const incomplete = parseOpdsCatalog(JSON.stringify({ publications: [{ links: [
    { rel: 'image', href: '', type: 'image/jpeg' }, artwork, { rel: 'thumbnail', href: '' }
  ] }] }), endpoint).publications[0]
  assert.deepEqual(opdsReadingPages(incomplete), [])
  assert.equal(opdsCover(incomplete), 'https://library.invalid/subpath/opds/cover.jpg')
  const stream = parseOpdsCatalog(opds1Fixture.replace(
    '<link rel="http://opds-spec.org/image"', '<link rel="http://vaemendis.net/opds-pse/stream" ' +
    'type="image/jpeg" href="../books/1/{pageNumber}?width={maxWidth}" pse:count="2"/>' +
    '<link rel="http://opds-spec.org/image"'), endpoint)
  assert.deepEqual(opdsReadingPages(stream.publications[0]).map(page => page.href),
    ['https://library.invalid/subpath/books/1/0?width=4096', 'https://library.invalid/subpath/books/1/1?width=4096'])
  assert.throws(() => parseOpdsCatalog('<html>Sign in</html>', endpoint))
  assert.throws(() => parseOpdsCatalog('{"error":"sign in"}', endpoint))
  const requested = []
  const client = new OpdsClient({ rootUrl: endpoint, authorization: 'Basic test-only', http: {
    async request(request) {
      requested.push(request.headers.authorization)
      return { status: 200, body: JSON.stringify({ images: [{ href: 'cover.jpg' }],
        readingOrder: ['001.jpg', '002.jpg'], resources: [{ href: 'also-not-a-page.jpg' }] }) }
    }
  } })
  // Browsing and refresh share this path. A stream wins over its artwork,
  // and a book offering only an archive must not turn into a two-page chapter.
  assert.deepEqual(await client.readingPages(stream.publications[0]), opdsReadingPages(stream.publications[0]))
  assert.deepEqual(await client.readingPages(opds1.publications[0]), [])
  assert.deepEqual(requested, [])
  for (const host of ['library.invalid', 'images.invalid']) {
    const pages = await client.readingPages({ links: [{ kind: OpdsLinkKind.SELF,
      href: 'https://' + host + '/book/manifest', type: 'application/divina+json' }], imageLinks: [] })
    assert.deepEqual(pages.map(page => page.href), ['https://' + host + '/book/001.jpg', 'https://' + host + '/book/002.jpg'])
  }
  assert.deepEqual(requested, ['Basic test-only', undefined])
  const feed = 'https://library.invalid/subpath/books/latest?page=1'
  const record = { kind: 'opds', serverId: 'srv', comicId: 'opds:srv:work', chapterId: 'opds:srv:chapter',
    title: 'From the next page', resourceId: 'a'.repeat(64), ...history.opdsHistoryLocator(endpoint, feed) }
  assert.equal(history.resolveOpdsHistoryFeed(endpoint, history.copyRemoteReadHistoryEntry(record)), feed)
  for (const query of ['page=1&token=private', 'page=1&page=2', 'page=key', 'page=1#private', 'signature=private']) {
    const path = '/subpath/books/latest?' + query
    assert.equal(history.opdsHistoryLocator(endpoint, 'https://library.invalid' + path), undefined)
    assert.equal(history.copyRemoteReadHistoryEntry({ ...record, opdsFeedPath: path }), undefined)
  }
  console.log('PASS OPDS parser fixture contracts')
} finally {
  globalThis.fetch = originalFetch
}
