const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.join(__dirname, '../entry/src/main/ets')
function load(relative, imports = {}, globals = {}) {
  const exports = {}
  const js = ts.transpileModule(fs.readFileSync(path.join(root, relative), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  new Function('exports', 'require', ...Object.keys(globals), js)(exports, name =>
    imports[name] ?? (['./SourceLocale', './SourceRequiredImageDecodeDeclaration', './SourceWebsitePolicy'].includes(name)
      ? load('sourceRuntime/' + name.substring(2) + '.ets') : {}), ...Object.values(globals))
  return exports
}

test('offline local image reads finish partial reads and reject premature EOF', async () => {
  let mode = 'truncated', position = 0, closed = 0, statTarget
  const io = { OpenMode: { READ_ONLY: 0 }, openSync: () => { position = 0; return { fd: 7 } },
    statSync: target => { statTarget = target; return { size: 4 } },
    readSync: (_fd, buffer) => {
      if (mode === 'truncated' && position >= 2) return 0
      const count = Math.min(mode === 'complete' ? 4 : 2, 4 - position, buffer.byteLength)
      new Uint8Array(buffer).set([1, 2, 3, 4].slice(position, position + count)); position += count
      return count
    },
    closeSync: () => { closed++ } }
  const adapter = functions('model/ReaderPageSourceAdapter.ets', ['readOfflineDownloadSourceBytes'], {
    fs: io, ReaderPageRenderKind: { LOCAL_FILE_IMAGE: 'local', SOURCE_TEXT_REQUEST: 'text', REMOTE_URL_IMAGE: 'remote' },
    parseComicZipPage: () => undefined,
  })
  const source = { kind: 'local', uri: '/image', imageUri: '/image' }
  await assert.rejects(adapter.readOfflineDownloadSourceBytes(source), /offline_source_image_read_incomplete/)
  assert.equal(closed, 1)
  mode = 'fragmented'
  assert.deepEqual([...new Uint8Array(await adapter.readOfflineDownloadSourceBytes(source))], [1, 2, 3, 4])
  assert.equal(statTarget, 7, 'the size must belong to the same opened file')
  assert.equal(closed, 2)
  mode = 'complete'
  assert.deepEqual([...new Uint8Array(await adapter.readOfflineDownloadSourceBytes(source))], [1, 2, 3, 4])
  assert.equal(closed, 3)
})
function functions(relative, names, globals) {
  if (relative === 'model/ReaderPageSourceAdapter.ets') {
    globals = { DiagnosticLogger: { info() {} },
      parsePdfPageUri: functions('import/PdfPageService.ets', ['parsePdfPageUri'], {}).parsePdfPageUri,
      parseComicZipPage: load('import/ComicZipPage.ets').parseComicZipPage, ...globals }
  }
  const source = fs.readFileSync(path.join(root, relative), 'utf8')
  const tree = ts.createSourceFile(relative, source, ts.ScriptTarget.Latest, true)
  const body = names.map(name => tree.statements.find(n => n.name?.text === name).getText(tree)).join('\n')
  const js = ts.transpileModule(body, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText
  return new Function('exports', ...Object.keys(globals), js + ';return {' + names.join(',') + '}')({}, ...Object.values(globals))
}

test('a restored shelf work ID cannot become the optional manga URL on an image request', () => {
  const host = load('sourceRuntime/SourceHostFeatures.ets')
  const adapter = functions('model/ReaderPageSourceAdapter.ets', ['isLocalFileUri', 'isRemoteHttpUrl',
    'readerPageIdAt', 'createReaderPageRenderSourceWithOfflinePath', 'ReaderImageRuntimeArgs', 'sourceImageMangaRoute'],
    { ReaderPageRenderKind: { REMOTE_URL_IMAGE: 'remote' }, ...host, DiagnosticLogger: { info() {} },
      ...functions('model/SourceLibraryComic.ets', ['sourceLibraryComicId'], {}) })
  const source = 'com.copymanga.koma', work = 'copymanga:book'
  const page = 'copymanga-page:book:chapter:111', url = 'https://images.example/112.webp'
  function args(route, id = work) {
    const item = adapter.createReaderPageRenderSourceWithOfflinePath({ comicId: source + ':' + id,
      sourceRuntimeId: source, sourceMangaUrl: route, pageIds: [page], pageUris: [url] }, 0, '', false)
    return JSON.parse(JSON.stringify(new adapter.ReaderImageRuntimeArgs(item.pageId, item.imageUri, item.sourceMangaUrl)))
  }
  assert.deepEqual(args(work), { pageId: page, url })
  const canonical = 'https://www.copy4000.com/comic/book'
  assert.equal(args(canonical, canonical).mangaUrl, canonical)
  assert.equal(args('/comic/book').mangaUrl, '/comic/book')
  assert.equal(args('copymanga:other').mangaUrl, 'copymanga:other')
  for (const operation of ['get_manga', 'get_chapters', 'get_pages', 'get_comments', 'get_image_request']) {
    const identity = operation === 'get_image_request' ? { pageId: work, url } : { mangaId: work }
    const send = mangaUrl => JSON.parse(host.sourceRequestWithHostFeatures(JSON.stringify({
      operation, sourceId: source, args: { ...identity, mangaUrl }
    }))).args
    assert.deepEqual(send(work), identity)
    assert.deepEqual(send('source://' + source + '/' + work), identity)
    for (const route of [canonical, '/comic/book', 'copymanga:other']) {
      assert.deepEqual(send(route), { ...identity, mangaUrl: route })
    }
  }
})

function fileCache(directory) {
  const io = { accessSync: fs.existsSync, mkdirSync: p => fs.mkdirSync(p, { recursive: true }),
    OpenMode: { WRITE_ONLY: 1, CREATE: 2, TRUNC: 4, READ_ONLY: 0 }, openSync: (p, mode) => ({ fd: fs.openSync(p, mode === 0 ? 'r' : 'w') }),
    closeSync: file => fs.closeSync(file.fd), statSync: target => typeof target === 'number' ? fs.fstatSync(target) : fs.statSync(target),
    renameSync: fs.renameSync,
    readSync: (fd, bytes) => fs.readSync(fd, new Uint8Array(bytes)),
    writeSync: (fd, bytes) => fs.writeSync(fd, typeof bytes === 'string' ? bytes : new Uint8Array(bytes)),
    unlinkSync: fs.unlinkSync, unlink: p => fs.promises.unlink(p), listFile: p => fs.promises.readdir(p),
    readTextSync: p => fs.readFileSync(p, 'utf8'),
    access: async p => fs.existsSync(p), stat: fs.promises.stat, rename: fs.promises.rename,
    open: async (p, mode) => ({ fd: fs.openSync(p, mode === 0 ? 'r' : 'w') }),
    close: async file => fs.closeSync(file.fd),
    write: async (fd, bytes) => fs.writeSync(fd, typeof bytes === 'string' ? bytes : new Uint8Array(bytes)) }
  const imageFileContent = functions('model/ImageFileContent.ets', ['isAvifFileType'], {})
  class Task {
    constructor(work, ...args) { this.run = () => work(...args) }
    setCloneList() {}
  }
  const { RemoteImageCacheStore } = load('model/RemoteImageCacheStore.ets', {
    '@kit.CoreFileKit': { fileIo: io }, './ImageFileContent': imageFileContent,
    '@kit.ArkTS': { buffer: Buffer, collections: { Map }, taskpool: { Task,
      execute: async (work, ...args) => typeof work === 'function' ? work(...args) : work.run() } },
  }, { Sendable: type => type })
  return { io, cache: new RemoteImageCacheStore(directory) }
}

test('host capability handoff preserves requests and validates plain text without interpreting markup', () => {
  const host = load('sourceRuntime/SourceHostFeatures.ets')
  const request = { operation: 'get_pages', settings: { enabled: true }, args: { chapterId: '123' } }
  const enriched = JSON.parse(host.sourceRequestWithHostFeatures(JSON.stringify(request)))
  assert.deepEqual(enriched.args, request.args)
  assert.deepEqual(enriched.settings, request.settings)
  assert(enriched.hostFeatures.includes('source_text_page_request_v1'))
  assert(enriched.hostFeatures.includes('source_http_batch_v1'))
  assert(!enriched.hostFeatures.includes('source_request_limits_v1'))
  const limited = JSON.parse(host.sourceRequestWithHostFeatures(JSON.stringify(request), false, false, true))
  assert(limited.hostFeatures.includes('source_request_limits_v1'))
  // The operation ABI includes hostCapabilities since d38065b1a (docs/source-runtime-abi.md).
  const hostCapabilities = { version: 1, body: { chunkBytes: 65536, maxBytes: 134217728, callBytes: 268435456, callObjects: 16 },
    http: { inlineBytes: 1048576, requestBytes: 1048576 } }
  assert.deepEqual(enriched.hostCapabilities, hostCapabilities)
  // The adopted language setting affects all same-site metadata requests too.
  for (const operation of ['search', 'get_manga', 'get_manga_list', 'get_listings', 'get_home', 'get_filters',
    'get_authentication', 'authenticate', 'logout']) {
    const original = { ...request, operation }
    const actual = JSON.parse(host.sourceRequestWithHostFeatures(JSON.stringify(original)))
    assert.deepEqual(actual, { ...original, hostFeatures: enriched.hostFeatures, hostCapabilities })
  }
  assert.deepEqual(JSON.parse(host.sourceRequestWithHostFeatures(JSON.stringify({ operation: 'get_settings' }))).hostFeatures,
    enriched.hostFeatures)
  assert.equal(host.sourceRequestWithHostFeatures('{'), '{')
  const { sourceTextPage } = load('model/SourceTextPageDescriptor.ets')
  const spec = { template: 'dm5-chapter-comments', heading: '', paragraphs: ['甲: 中文 & <literal> 😀'] }
  assert.deepEqual(sourceTextPage(spec), spec)
  assert.deepEqual(sourceTextPage({ ...spec, template: 'zaimanhua-chapter-comments' }),
    { ...spec, template: 'zaimanhua-chapter-comments' })
  assert.throws(() => sourceTextPage({ ...spec, template: 'remote-html' }))
  assert.throws(() => sourceTextPage({ ...spec, paragraphs: [123] }))
  assert.throws(() => sourceTextPage({ ...spec, paragraphs: ['x'.repeat(64001)] }))
})

test('ordinary cached chapter images skip ticket retrieval when the source-body cache misses', async () => {
  const directory = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'reader-wire-cache-'))
  const { cache } = fileCache(directory)
  const entry = { enabled: true, manifestVersion: '1', wasmPath: '/installed/source.wasm' }
  const adapter = functions('model/ReaderPageSourceAdapter.ets',
    ['sourceImageMangaRoute', 'sourceRemoteImageCacheKey', 'sourceBodyImageCacheKey', 'cachedSourceImage',
      'fetchAndCacheSourceRuntimeRemoteImage'], {
      readerImageCacheStore: cache,
      SourceWorkerPriority: { FOREGROUND: 0 },
      appSourceRuntimeRegistry: { lookup: () => ({ entry }) },
      sourceWebPackageIdentity: () => 'installed-package',
      sourceImageProcessingFingerprint: () => 'settings',
      resolveSourceRuntimeImageRequest: async () => { throw new Error('unnecessary image ticket request') },
    })
  const source = 'test-source', uri = 'https://images.invalid/chapter/page', pageId = 'page'
  try {
    const seed = adapter.sourceRemoteImageCacheKey(source, uri, pageId)
    const original = await cache.put(uri, undefined, Uint8Array.of(1, 2, 3, 4).buffer, seed)
    assert.equal(await adapter.fetchAndCacheSourceRuntimeRemoteImage(source, uri, pageId), original)
    const body = await cache.put(uri, undefined, Uint8Array.of(5, 6).buffer, seed + ':body:installed-package:settings')
    assert.equal(await adapter.fetchAndCacheSourceRuntimeRemoteImage(source, uri, pageId), body)
  } finally {
    await cache.clear()
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('a source can recover a failed page with one declared alternate URL', async () => {
  const { validSourceWebsitePolicy, sourceImageFallbackUrl } = load('sourceRuntime/SourceWebsitePolicy.ets',
    { '@kit.ArkTS': { url: { URL } } })
  const rule = {
    origin: 'https://images.invalid', pathPrefix: '/gallery/', status: 429, parameter: 'w', value: '1300',
  }
  const policy = { imageQueryFallbacks: [rule] }
  assert.equal(validSourceWebsitePolicy(policy), true)
  assert.equal(validSourceWebsitePolicy({ imageQueryFallbacks: [{ ...rule, status: 403 }] }), false)
  const primary = 'https://images.invalid/gallery/11.jpg'
  const alternate = primary + '?w=1300'
  const body = Uint8Array.of(0xff, 0xd8, 0xff, 0xd9).buffer
  const trace = { info() {}, finish() {}, warn() {} }

  async function fetch(replies, expectedUrls, failure, url = primary, entryPolicy = policy, responseErrors) {
    const pending = [...replies]
    const requested = []
    const adapter = functions('model/ReaderPageSourceAdapter.ets', ['downloadReaderRemoteBytes'], {
      appSourceRuntimeRegistry: { lookup: () => ({ entry: { websitePolicy: entryPolicy } }) },
      waitForSourceRequestSlot: async () => {},
      DiagnosticLogger: { begin: () => trace, warn() {}, info() {}, errorSummary: () => '' },
      http: {
        RequestMethod: { GET: 'GET' }, HttpDataType: { ARRAY_BUFFER: 2 },
        createHttp: () => ({
          on(event, listener) { if (event === 'headersReceive') this.onHeaders = listener },
          async request(target) {
            requested.push(target)
            const [status, headers] = pending.shift()
            this.onHeaders?.(headers ?? {})
            return { responseCode: status, result: body }
          },
          destroy() {},
        }),
      },
      sourceImageFallbackUrl,
      sourceImageResponseError: status => new Error('reader_remote_image_http_' + status),
      httpHeadersForReaderRequest: () => ({}), hasSourceChallengeHeader: headers => headers['cf-mitigated'] === 'challenge',
      readerImageResponseLength: () => ({ declared: -1, stream: 0 }),
      readerImageDiagnosticTarget: () => '', readerImageHeaderNames: () => '', readerImageTicketBytes: () => 0,
      READER_IMAGE_READ_TIMEOUT_MS: 1000, LARGE_READER_IMAGE_READ_TIMEOUT_MS: 1000,
      COVER_IMAGE_READ_TIMEOUT_MS: 1000, COVER_IMAGE_CONNECT_TIMEOUT_MS: 1000,
      READER_IMAGE_CONNECT_TIMEOUT_MS: 1000, READER_PAGE_IMAGE_BUFFER_BYTES: 1024, NETWORKKIT_DEFAULT_BUFFER_BYTES: 1024,
      SourceRuntimeError: class extends Error {},
    })
    const download = adapter.downloadReaderRemoteBytes(url, undefined, 'fixture', undefined, true, responseErrors)
    if (failure === undefined) assert.equal(await download, body)
    else await assert.rejects(download, new RegExp('reader_remote_image_http_' + failure))
    assert.deepEqual(requested, expectedUrls)
    assert.equal(pending.length, 0)
  }

  await fetch([[200]], [primary])
  await fetch([[429], [200]], [primary, alternate])
  await fetch([[429], [429]], [primary, alternate], 429)
  await fetch([[429, { 'Retry-After': '60' }]], [primary], 429)
  await fetch([[429, { 'cf-mitigated': 'challenge' }]], [primary], 429)
  await fetch([[429]], [primary], 429, primary, policy, { 429: 'image_quota_exhausted' })
  await fetch([[429]], [primary], 429, primary, {})
  const signed = primary + '?token=example'
  await fetch([[429]], [signed], 429, signed)
  const oldPolicy = { imageUrlFallbacks: [{ from: 'images.invalid', to: 'backup.invalid' }] }
  await fetch([[404], [200]], [primary, primary.replace('images.invalid', 'backup.invalid')], undefined, primary, oldPolicy)
})

test('covers reuse the same cached original across shelf locators and detail routes; chapter routes stay isolated', async () => {
  const directory = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'koma-cover-route-cache-'))
  const { cache } = fileCache(directory)
  const requests = []
  const entry = { sourceId: 'source', enabled: true, manifestVersion: '1', wasmPath: '/source.wasm' }
  const adapter = functions('model/ReaderPageSourceAdapter.ets', ['sourceImageMangaRoute', 'sourceRemoteImageCacheKey',
    'sourceBodyImageCacheKey', 'cachedSourceImage', 'fetchAndCacheSourceRuntimeRemoteImage',
    'fetchAndCacheSourceRuntimeCoverImage'], {
    readerImageCacheStore: cache, SourceWorkerPriority: { FOREGROUND: 0, BACKGROUND: 1 },
    appSourceRuntimeRegistry: { lookup: () => ({ entry }) }, sourceWebPackageIdentity: () => 'package',
    sourceImageProcessingFingerprint: () => 'settings', DiagnosticLogger: { info() {} },
    resolveSourceRuntimeImageRequest: async (_source, uri, id, route) => {
      requests.push({ id, route })
      return { url: uri }
    },
    downloadReaderRemoteBytes: async () => Uint8Array.of(1, 2, 3).buffer,
    fetchReaderRemoteFile: async (store, uri, headers, fetch, key) => store.getOrFetch(uri, headers, fetch, key),
    maintainReaderImageCacheAfterWrite: async () => {},
  })
  const uri = 'https://images.invalid/cover.jpg', route = 'https://site.invalid/detail/584'
  try {
    const detail = await adapter.fetchAndCacheSourceRuntimeCoverImage('source', uri, 'work:584', route)
    assert.equal(await adapter.fetchAndCacheSourceRuntimeCoverImage('source', uri, 'work:584',
      'source://source/work:584'), detail)
    assert.equal(await adapter.fetchAndCacheSourceRuntimeCoverImage('source', uri, 'work:584',
      'https://old-site.invalid/detail/584', {}), detail)
    assert.deepEqual(requests, [{ id: 'work:584', route }])
    assert.deepEqual([...fs.readFileSync(detail)], [1, 2, 3])
    // Cold misses still hand the route to the source; another work/URI never
    // borrows this cover, and ordinary chapter identities keep their routes.
    await adapter.fetchAndCacheSourceRuntimeCoverImage('source', uri, 'work:585', route)
    await adapter.fetchAndCacheSourceRuntimeCoverImage('source', uri + '?new', 'work:584', route)
    await adapter.fetchAndCacheSourceRuntimeRemoteImage('source', uri, 'page:1', route)
    await adapter.fetchAndCacheSourceRuntimeRemoteImage('source', uri, 'page:1', route + '/other')
    assert.equal(requests.length, 5)
    assert.equal(requests.at(-1).route, route + '/other')
  } finally {
    await cache.clear()
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('a source update reuses a proven public cover and keeps required decoding package-scoped', async () => {
  const directory = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'koma-cover-update-cache-'))
  const { cache } = fileCache(directory)
  const uri = 'https://images.invalid/cover.jpg'
  let entry, request, resolutions = 0, downloads = 0
  const install = version => {
    entry = { sourceId: 'test-source', enabled: true, manifestVersion: String(version),
      wasmPath: `/installed/${version}/source.wasm`, requiredImageDecodes: ['wasm_image_v1'] }
  }
  const adapter = functions('model/ReaderPageSourceAdapter.ets', [
    'sourceImageMangaRoute', 'sourceRemoteImageCacheKey', 'processedSourceImageCacheKey',
    'publicSourceCoverCacheKey', 'sourceTextRequestCurrent', 'restoreSourceProcessorResponse',
    'fetchAndCacheSourceProcessedImage', 'fetchAndCacheSourceRuntimeRemoteImage',
    'fetchAndCacheSourceRuntimeCoverImage',
  ], {
    readerImageCacheStore: cache, SourceWorkerPriority: { FOREGROUND: 0, BACKGROUND: 1 },
    SOURCE_IMAGE_PROCESSOR_KIND: 'wasm_image_v1',
    appSourceRuntimeRegistry: { lookup: () => ({ ok: true, entry }) },
    appSourceSettingsStore: { loadForSource: () => ({}) }, sourceSettingsFingerprint: JSON.stringify,
    sourcePublicCoverHeaders: load('model/SourceModels.ets').sourcePublicCoverHeaders,
    sourceImageFallbackUrl: load('sourceRuntime/SourceWebsitePolicy.ets').sourceImageFallbackUrl,
    util: { TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value) } } },
    DiagnosticLogger: { info() {} },
    maintainReaderImageCacheAfterWrite: async () => {},
    resolveSourceRuntimeImageRequest: async () => { resolutions += 1; return request },
    downloadReaderRemoteBytes: async () => { downloads += 1; return Uint8Array.of(8, 21).buffer },
    SourceRequiredImageDecodeService: { decodeBytes: async (_bytes, _hint, source) =>
      ({ bytes: Uint8Array.of(Number(source.manifestVersion)).buffer }) },
  })
  const cover = () => adapter.fetchAndCacheSourceRuntimeCoverImage('test-source', uri, 'work-1')
  try {
    install(1)
    request = { url: uri, headers: { Referer: 'https://site.invalid/' } }
    const original = await cover()
    assert.equal(await cover(), original)
    assert.equal(resolutions, 1)

    install(2)
    request = { url: uri, headers: { referer: 'https://site.invalid/' } }
    assert.equal(await cover(), original)
    assert.equal(resolutions, 2)
    assert.equal(downloads, 1)

    install(3)
    request = { ...request, requiredImageDecode: { kind: 'wasm_image_v1', bytes: 'transform' } }
    const transformed = await cover()
    assert.notEqual(transformed, original)
    assert.deepEqual([...fs.readFileSync(transformed)], [3])

    install(4)
    assert.deepEqual([...fs.readFileSync(await cover())], [4])

    install(5)
    request = { url: uri, headers: { Authorization: 'example' } }
    assert.notEqual(await cover(), original)
    assert.equal(downloads, 4)
  } finally {
    await cache.clear()
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('offline downloads reuse reader originals and canonical source output, and request missing pages', async () => {
  const directory = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'koma-offline-reader-cache-'))
  const { cache } = fileCache(directory)
  const required = load('model/SourceRequiredImageDecode.ets')
  const kinds = { LOCAL_FILE_IMAGE: 'local', REMOTE_URL_IMAGE: 'remote', SOURCE_TEXT_REQUEST: 'text' }
  const entry = { sourceId: 'test-source', enabled: true, manifestVersion: '1', wasmPath: '/installed/source.wasm' }
  const wasm = { ...entry, sourceId: 'processor', requiredImageDecodes: ['wasm_image_v1'] }
  const stripes = { kind: 'jm_stripes_v1', rows: 10 }
  const processor = { kind: 'wasm_image_v1', bytes: 'processor-settings' }
  const image = name => ({ kind: kinds.REMOTE_URL_IMAGE, sourceRuntimeId: entry.sourceId, pageId: name,
    sourceMangaUrl: 'source://test-source/work', imageUri: 'https://images.invalid/' + name })
  const requests = []
  let evictedPath
  const bytes = (...values) => Uint8Array.of(...values).buffer
  const adapter = functions('model/ReaderPageSourceAdapter.ets', ['sourceImageMangaRoute', 'sourceRemoteImageCacheKey',
    'sourceBodyImageCacheKey', 'sourceImageProcessingBytes', 'processedSourceImageCacheKey', 'retainRequiredDecode',
    'readOfflineDownloadCache', 'cachedImageProcessing', 'retainCachedProcessing',
    'fetchOfflineDownloadProcessedSource', 'fetchOfflineDownloadSource', 'readOfflineDownloadSourceBytes',
    'fetchReaderRemoteSourceBytes'], {
    ...required, readerImageCacheStore: cache, ReaderPageRenderKind: kinds, SOURCE_IMAGE_PROCESSOR_KIND: 'wasm_image_v1',
    DiagnosticLogger: { info() {} }, appSourceRuntimeRegistry: {
      lookup: id => ({ entry: id === wasm.sourceId ? wasm : entry }),
    },
    util: { TextEncoder: class { encodeInto(text) { return new TextEncoder().encode(text) } } },
    sourceRequiredImageDecode: hint => hint.kind === 'wasm_image_v1' ? hint : required.sourceRequiredImageDecode(hint),
    sourceImageProcessingFingerprint: () => 'fingerprint', sourceWebPackageIdentity: () => 'package',
    appSourceSettingsStore: { loadForSource: () => ({}) }, sourceSettingsFingerprint: () => 'settings',
    sourceTextRequestCurrent: () => true,
    readSourceImageBytes: async file => {
      if (file === evictedPath) fs.rmSync(file)
      return Uint8Array.from(fs.readFileSync(file)).buffer
    },
    resolveSourceRuntimeImageRequest: async (_id, uri, pageId) => {
      requests.push('descriptor:' + pageId)
      return { url: uri, headers: { Referer: 'https://site.invalid' }, requiredImageDecode: pageId === 'evicted' ? stripes : undefined }
    },
    resolveReaderRemoteRequest: async uri => ({ url: uri, requestUrl: uri + '?private-token', headers: { Authorization: 'test' } }),
    downloadReaderRemoteBytesWithRetry: async (url, headers) => {
      requests.push('get:' + url.split('/').at(-1))
      assert.deepEqual(headers, { Referer: 'https://site.invalid' })
      return bytes(4, 5, 6)
    },
  })
  const read = async source => [...new Uint8Array(await adapter.fetchReaderRemoteSourceBytes(source))]
  const seedFor = source => adapter.sourceRemoteImageCacheKey(source.sourceRuntimeId, source.imageUri, source.pageId,
    adapter.sourceImageMangaRoute(source.sourceMangaUrl))
  const putOriginal = async (source, values, descriptor) => {
    const key = seedFor(source)
    return cache.getOrFetch(source.imageUri, undefined, async () => bytes(...values), key, false, undefined,
      { seed: key + ':processing:fingerprint', bytes: () => adapter.sourceImageProcessingBytes(descriptor) })
  }
  try {
    const cached = image('cached')
    const banner = { rules: ['fixture'] }
    await putOriginal(cached, [1, 2, 3], { imageProcessing: banner })
    const scrambled = image('scrambled')
    await putOriginal(scrambled, [7, 8, 9], { requiredImageDecode: stripes })
    const evicted = image('evicted')
    evictedPath = await putOriginal(evicted, [0], { requiredImageDecode: stripes })
    const legacy = image('legacy')
    await cache.put(legacy.imageUri, undefined, bytes(1, 3, 5), seedFor(legacy))
    const body = image('body')
    await cache.put(body.imageUri, undefined, bytes(6, 7), seedFor(body) + ':body:package:fingerprint')
    const canonical = { ...image('canonical'), sourceRuntimeId: wasm.sourceId }
    const processedKey = adapter.processedSourceImageCacheKey(wasm, canonical.imageUri, canonical.pageId,
      adapter.sourceImageMangaRoute(canonical.sourceMangaUrl), 'settings', '')
    await cache.getOrFetch('source-processed.img', undefined, async () => bytes(9, 8), processedKey, false,
      undefined, { seed: processedKey + ':processing', bytes: () => adapter.sourceImageProcessingBytes({
        imageProcessing: banner, requiredImageDecode: processor,
      }) })
    const direct = { ...image('direct'), sourceRuntimeId: undefined }
    await cache.put(direct.imageUri, { Authorization: 'test' }, bytes(3, 2))
    assert.deepEqual(await read(cached), [1, 2, 3])
    assert.deepEqual(cached.imageProcessing, banner)
    assert.equal(cached.imageProcessingResolved, true)
    assert.deepEqual(await read(scrambled), [7, 8, 9])
    assert.deepEqual(scrambled.requiredImageDecode, stripes)
    assert.equal(scrambled.requiredImageDecodeResolved, undefined)
    assert.deepEqual(await read(body), [6, 7])
    assert.deepEqual(await read(canonical), [9, 8])
    assert.deepEqual(canonical.imageProcessing, banner)
    assert.equal(canonical.requiredImageDecodeResolved, true)
    assert.deepEqual(await read(direct), [3, 2])
    assert.deepEqual(requests, [])
    assert.deepEqual(await read(legacy), [1, 3, 5])
    assert.deepEqual(await read(evicted), [4, 5, 6])
    assert.deepEqual(await read(image('missing')), [4, 5, 6])
    assert.deepEqual(requests, ['descriptor:legacy', 'descriptor:evicted', 'get:evicted', 'descriptor:missing', 'get:missing'])
  } finally {
    await cache.clear()
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('required image decoding discovers declared old cache, fails closed, and precedes optional processing', async () => {
  const required = load('model/SourceRequiredImageDecode.ets')
  let entry = { enabled: true, manifestVersion: '1', wasmPath: '/installed/source.wasm' }
  let sidecar, calls = 0, fail = false, rows = 10
  const decoded = [], hint = { kind: 'jm_stripes_v1', rows: 10 }
  const cache = { getReaderPage: async (_imageSeed, metadataSeed) => ({ imagePath: 'wire-cache',
    metadataText: metadataSeed === undefined || sidecar === undefined ? undefined : JSON.stringify(sidecar) }),
    put: async (_url, _headers, bytes) => { sidecar = JSON.parse(Buffer.from(bytes).toString()); return 'sidecar' } }
  const kinds = { LOCAL_FILE_IMAGE: 'local', REMOTE_URL_IMAGE: 'remote', SOURCE_TEXT_REQUEST: 'text' }
  const adapter = functions('model/ReaderPageSourceAdapter.ets', ['sourceImageMangaRoute', 'sourceRemoteImageCacheKey', 'fetchAndCacheSourceRuntimeRemoteImage',
    'sourceBodyImageCacheKey', 'cachedSourceImage', 'sourceImageProcessingBytes',
    'retainRequiredDecode', 'prepareSourcePagePresentation', 'fetchAndCacheReaderRemoteSource'], {
    ...required, ReaderPageRenderKind: kinds, readerImageCacheStore: cache, SourceWorkerPriority: { FOREGROUND: 1 },
    appSourceRuntimeRegistry: { lookup: () => ({ entry }) }, sourceImageProcessingFingerprint: () => 'settings-identity',
    parsePdfPageUri: () => undefined,
    sourceWebPackageIdentity: () => 'installed-package', SOURCE_IMAGE_PROCESSOR_KIND: 'wasm_image_v1',
    util: { TextEncoder: class { encodeInto(text) { return new TextEncoder().encode(text) } } },
    fetchAndCacheSourceProcessedImage: async () => 'already-decoded',
    resolveSourceRuntimeImageRequest: async () => { calls++; if (fail) throw Error('descriptor failed'); return { url: 'image', requiredImageDecode: { ...hint, rows } } },
    SourceRequiredImageDecodeService: { prepare: async (raw, rule) => { decoded.push([raw, rule]); return 'canonical' } },
    maintainReaderImageCacheAfterWrite: async () => {}, canDiscoverSourceImageProcessing: () => false,
  })
  const source = () => ({ kind: kinds.REMOTE_URL_IMAGE, sourceRuntimeId: 'new-source', pageId: 'p', imageUri: 'https://cdn.invalid/image' })
  assert.equal(await adapter.fetchAndCacheReaderRemoteSource(source()), 'wire-cache')
  assert.equal(calls, 0, 'ordinary legacy cache adds no descriptor dependency')
  entry = { ...entry, requiredImageDecodes: ['jm_stripes_v1'] }
  assert.equal(await adapter.fetchAndCacheReaderRemoteSource(source(), {}, false, { policy: 'off' }), 'canonical')
  assert.equal(calls, 1); assert.deepEqual(decoded[0], ['wire-cache', hint])
  assert.equal(await adapter.fetchAndCacheReaderRemoteSource(source()), 'canonical')
  assert.equal(calls, 1, 'a known sidecar does not refetch the descriptor')
  sidecar = undefined; fail = true
  await assert.rejects(adapter.fetchAndCacheReaderRemoteSource(source()), /descriptor failed/)
  fail = false; rows = 12
  await assert.rejects(adapter.fetchAndCacheReaderRemoteSource({ ...source(), requiredImageDecode: hint }), /conflict/)
  const before = decoded.length
  assert.equal(await adapter.fetchAndCacheReaderRemoteSource({ kind: kinds.LOCAL_FILE_IMAGE, uri: 'file:///offline-canonical', imageUri: 'offline-canonical',
    requiredImageDecode: hint, requiredImageDecodeResolved: true }), 'offline-canonical')
  assert.equal(decoded.length, before, 'downloaded canonical bytes are not decoded twice')
  entry = { ...entry, requiredImageDecodes: ['wasm_image_v1'] }
  const saved = { ...source(), requiredImageDecode: hint }
  assert.equal(await adapter.fetchAndCacheReaderRemoteSource(saved), 'already-decoded')
  assert.equal(saved.requiredImageDecodeResolved, true)
  assert.equal(decoded.length, before, 'a pre-upgrade page hint cannot reprocess the new package output')
  assert.equal(await adapter.fetchAndCacheReaderRemoteSource({ kind: kinds.LOCAL_FILE_IMAGE, uri: 'file:///local-wire', imageUri: 'local-wire',
    requiredImageDecode: hint }), 'canonical')
})

test('native worker follows the adopted comment cutoff and minimum height without changing existing templates', async () => {
  // Fixed paragraph metrics exercise layout policy and paint placement, not
  // HarmonyOS glyph shaping or PNG output, which require an installed route.
  let bitmapSize
  let painted
  let released = 0
  const metrics = { '章末吐槽：': [40, 1], heading: [40, 1], small: [30, 1],
    full: [1700, 20], oversized: [2000, 24], single: [100, 1] }
  const paragraph = (value, width, size, bold, notes) => {
    const [height, lines] = metrics[value]
    return { getHeight: () => height, getLineCount: () => lines,
      paint: (_canvas, x, y) => painted.push({ value, x, y, width, size, bold, notes }) }
  }
  const image = { PixelMapFormat: { RGBA_8888: 1 }, AlphaType: { OPAQUE: 1 },
    createPixelMap: async (_buffer, options) => { bitmapSize = options.size; return { release: async () => released++ } },
    createImagePacker: () => ({ packToData: async () => new ArrayBuffer(1), release: async () => released++ }) }
  const { renderSourceTextPageWorker } = load('model/SourceTextPageRenderer.ets', {
    '@kit.ImageKit': { image }, '@kit.ArkGraphics2D': { drawing: { Canvas: class { drawColor() {} } } },
    './SourceTextPageDescriptor': load('model/SourceTextPageDescriptor.ets'),
    './SourceTextPageLayout': { sourceTextParagraph: paragraph },
  })
  const render = async (template, paragraphs, heading = '') => {
    painted = []; await renderSourceTextPageWorker({ template, heading, paragraphs })
  }
  await render('zaimanhua-chapter-comments', ['small'])
  assert.deepEqual(bitmapSize, { width: 1080, height: 1080 })
  assert.deepEqual(painted, [
    { value: '章末吐槽：', x: 50, y: 25, width: 980, size: 36, bold: true, notes: false },
    { value: 'small', x: 50, y: 95, width: 980, size: 30, bold: false, notes: false },
  ])
  await render('zaimanhua-chapter-comments', ['full', 'oversized', 'small'])
  assert.deepEqual(painted.map(p => p.value), ['章末吐槽：', 'full', 'small'])
  assert.equal(painted[2].y, 1825)
  assert.equal(bitmapSize.height, 1880)
  await render('zaimanhua-chapter-comments', ['full', 'single', 'small'])
  assert.deepEqual(painted.map(p => p.value), ['章末吐槽：', 'full'])
  assert.equal(bitmapSize.height, 1820)
  await render('dm5-chapter-comments', ['oversized', 'small'])
  assert.deepEqual(painted, [])
  assert.deepEqual(bitmapSize, { width: 1080, height: 32 })
  await render('webtoon-author-notes', ['small'], 'heading')
  assert.deepEqual(bitmapSize, { width: 1000, height: 120 })
  assert.deepEqual(painted.map(p => [p.value, p.x, p.y, p.notes]), [['heading', 50, 25, true], ['small', 50, 65, true]])
  assert.equal(released, 10)
  const { sourceTextPage, sourceTextPageRequest } = load('model/SourceTextPageDescriptor.ets')
  const custom = { template: 'layout_v1', heading: 'heading', paragraphs: ['full', 'oversized', 'small'],
    layout: { width: 1080, paddingX: 50, paddingY: 25, fontSize: 30, headingSize: 36,
      gap: 30, minHeight: 1080, maxHeight: 1920, flow: 'blocks', overflow: 'skipMultiline' } }
  assert.equal(sourceTextPageRequest({ template: custom.template }).template, custom.template)
  painted = []
  await renderSourceTextPageWorker(sourceTextPage(custom))
  assert.equal(bitmapSize.height, 1880)
  assert.deepEqual(painted.map(p => [p.value, p.y]), [['heading', 25], ['full', 95], ['small', 1825]])
  for (const invalid of [{ maxHeight: 16385 }, { paddingX: 540 }, { gap: -1 }, { fontSize: 30.5 },
    { overflow: 'unknown' }, { minHeight: 1921 }]) {
    assert.throws(() => sourceTextPage({ ...custom, layout: { ...custom.layout, ...invalid } }))
  }

})

test('text page releases its pixel map when the encoder cannot be created or released', async () => {
  for (const fail of ['create', 'release']) {
    const released = []
    const image = { PixelMapFormat: { RGBA_8888: 1 }, AlphaType: { OPAQUE: 1 },
      createPixelMap: async () => ({ release: async () => { released.push('pixels') } }),
      createImagePacker: () => {
        if (fail === 'create') throw Error('packer create failed')
        return { packToData: async () => new ArrayBuffer(1), release: async () => {
          released.push('packer'); throw Error('packer release failed')
        } }
      } }
    const { renderSourceTextPageWorker } = load('model/SourceTextPageRenderer.ets', {
      '@kit.ImageKit': { image }, '@kit.ArkGraphics2D': { drawing: { Canvas: class { drawColor() {} } } },
      './SourceTextPageDescriptor': load('model/SourceTextPageDescriptor.ets'),
      './SourceTextPageLayout': {},
    })
    await assert.rejects(renderSourceTextPageWorker({ template: 'dm5-chapter-comments', heading: '', paragraphs: [] }),
      new RegExp(`packer ${fail} failed`))
    assert.deepEqual(released, fail === 'create' ? ['pixels'] : ['packer', 'pixels'])
  }
})

test('deferred text keeps the body available, retries only its page, and shares prepared files with export', async () => {
  const descriptor = load('model/SourceTextPageDescriptor.ets')
  const feature = load('sourceRuntime/SourceHostFeatures.ets')
  const hydrate = functions('model/SourceChapterPageHydrator.ets', ['optionalSourceString', 'optionalSourceNumber',
    'sourcePageImageRecord', 'sourcePageImageUrl', 'sourcePageDimension', 'sourcePageId', 'pagesFromSourceRows'], {
    ...descriptor, normalizeSourceImageUrl: value => value,
    cacheSourceTextPageImage: async () => { throw Error('get_pages must not render the deferred page') },
  })
  const pages = await hydrate.pagesFromSourceRows('book', 'chapter', [
    { id: 'body', image: { kind: 'url', url: 'https://images.example/body.jpg' } },
    { id: 'chapter-comments:1/2', image: { kind: 'text_request', textRequest: { template: 'zaimanhua-chapter-comments' } } },
  ])
  assert.equal(pages[0].uri, 'https://images.example/body.jpg')
  assert.equal(pages[1].uri, 'chapter-comments:1/2')
  const persistence = functions('model/LibraryPersistence.ets', ['assertPersistedObject', 'assertStringField',
    'assertNumberField', 'assertOptionalNumberField', 'assertValidPersistedPage', 'persistPage', 'hydratePage'], descriptor)
  const restored = persistence.hydratePage(JSON.parse(JSON.stringify(persistence.persistPage(pages[1]))))
  assert.deepEqual(restored.sourceTextRequest, { template: 'zaimanhua-chapter-comments' })
  const session = functions('model/ReaderSessionStore.ets', ['cloneReaderSessionConfig'], descriptor)
  const config = session.cloneReaderSessionConfig({ comicId: 'book', chapterId: 'chapter', chapterIds: ['chapter'],
    totalPages: 2, pageIds: pages.map(p => p.id), pageUris: pages.map(p => p.uri),
    pageTextRequests: [undefined, restored.sourceTextRequest], sourceRuntimeId: 'source' })
  restored.sourceTextRequest.template = 'outside change'
  assert.equal(config.pageTextRequests[1].template, 'zaimanhua-chapter-comments')

  const directory = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'koma-deferred-text-'))
  const { cache, io } = fileCache(directory)
  let useLayout = false
  let settings = { COMMENTS: true }, calls = 0, renders = 0, fail = true, changeDuringRequest = false, changeDuringMaintenance = false
  const entry = { sourceId: 'source', enabled: true, manifestVersion: '1', wasmPath: '/installed/1/source.wasm',
    capabilities: ['imageRequest'], wasmBytes: new Uint8Array([1]) }
  const error = load('model/SourceRuntimeError.ets', { '../i18n/AppStrings': { AppStrings: {
    get: () => 'Source failure', format: () => 'Source failure HTTP 503',
  } } })
  const kinds = { LOCAL_FILE_IMAGE: 'local', REMOTE_URL_IMAGE: 'remote', URI_PLACEHOLDER: 'missing', SOURCE_TEXT_REQUEST: 'deferred' }
  const adapter = functions('model/ReaderPageSourceAdapter.ets', ['sourceImageMangaRoute', 'ReaderImageRuntimeArgs',
    'ReaderImageRuntimeHostHints', 'readerImageRequestForPage', 'runReaderSourceImageOperation', 'sourceTextRequestCurrent',
    'fetchAndCacheSourceRuntimeTextPage', 'readerPageIdAt', 'createReaderPageRenderSourceWithOfflinePath',
    'fetchAndCacheReaderRemoteSource', 'readOfflineDownloadSourceBytes', 'fetchReaderRemoteSourceBytes'], {
    ...descriptor, ...feature, ...error, fs: io, ReaderPageRenderKind: kinds, readerImageCacheStore: cache,
    SourceWorkerPriority: { FOREGROUND: 1 },
    appSourceRuntimeRegistry: { lookup: () => ({ ok: true, entry }) },
    appSourceSettingsStore: { loadForSource: () => ({ ...settings }) }, sourceSettingsFingerprint: JSON.stringify,
    configureSourceRequestPolicy() {}, sourceHttpIdentityJson: () => '{}',
    diagnoseSourceOperation: (_request, execute) => execute(), taskpool: { execute: (fn, ...args) => fn(...args) },
    maintainReaderImageCacheAfterWrite: async () => { if (changeDuringMaintenance) settings = { COMMENTS: false } },
    createReaderOfflineMissingUri: () => 'offline-missing',
    renderSourceTextPage: async spec => { renders++; assert.equal(spec.template, useLayout ? 'layout_v1' : 'zaimanhua-chapter-comments'); return Uint8Array.of(1, 2, 3, 4).buffer },
    executeReaderSourceImageRequestOperation: async request => {
      calls++; const req = JSON.parse(request)
      assert.equal(req.operation, 'get_image_request'); assert.equal(req.args.pageId, 'chapter-comments:1/2')
      assert.equal(req.args.url, ''); assert(req.hostFeatures.includes('source_text_page_request_v1'))
      if (useLayout) {
        assert.equal(req.args.textTemplate, 'layout_v1')
        assert(req.hostFeatures.includes('source_text_layout_v1'))
        return JSON.stringify({ok:true, data:{image:{kind:'text',text:{template:'layout_v1',heading:'尾声',
          paragraphs:['真实文字'], layout:{width:880,paddingX:25,paddingY:10,fontSize:28,headingSize:32,
            gap:5,minHeight:0,maxHeight:1600,flow:'blocks',overflow:'stop'}}}}})
      }
      assert.equal(req.args.textTemplate, undefined)
      if (changeDuringRequest) settings = { COMMENTS: false }
      return JSON.stringify(fail ? { ok: false, error: { code: 'http_error', status: 503 } } :
        { ok: true, data: { image: { kind: 'text', text: { template: 'zaimanhua-chapter-comments', paragraphs: ['真实文字'] } } } })
    },
  })
  try {
    const source = adapter.createReaderPageRenderSourceWithOfflinePath(config, 1, '', false)
    assert.equal(source.kind, kinds.SOURCE_TEXT_REQUEST)
    await assert.rejects(adapter.fetchAndCacheReaderRemoteSource(source), e => e instanceof error.SourceRuntimeError && e.diagnostic.status === 503)
    assert.equal(pages[0].uri, 'https://images.example/body.jpg')
    fail = false
    const first = await adapter.fetchAndCacheReaderRemoteSource(source)
    assert(fs.existsSync(first)); assert.equal(calls, 2); assert.equal(renders, 1)
    assert.deepEqual(new Uint8Array(await adapter.fetchReaderRemoteSourceBytes(source)), Uint8Array.of(1, 2, 3, 4))
    assert.equal(calls, 2)
    await adapter.fetchAndCacheReaderRemoteSource(source, undefined, true)
    assert.equal(calls, 3); assert.equal(renders, 2)
    changeDuringRequest = true
    await assert.rejects(adapter.fetchAndCacheReaderRemoteSource(source, undefined, true), /source_text_request_stale/)
    assert.equal(renders, 2)
    changeDuringRequest = false; settings = { COMMENTS: true }; changeDuringMaintenance = true
    await assert.rejects(adapter.fetchAndCacheReaderRemoteSource(source), /source_text_request_stale/)
    assert.equal(adapter.createReaderPageRenderSourceWithOfflinePath(config, 1, '', true).kind, kinds.URI_PLACEHOLDER)
    assert.equal(adapter.createReaderPageRenderSourceWithOfflinePath(config, 1, first, true).kind, kinds.LOCAL_FILE_IMAGE)
    changeDuringMaintenance = false; settings = { COMMENTS: true }; useLayout = true
    const custom = { ...source, sourceTextRequest: {template:'layout_v1'} }
    const next = await adapter.fetchAndCacheReaderRemoteSource(custom)
    assert.notEqual(next, first)
    assert.equal(renders, 3)
  } finally {
    await cache.clear()
    fs.rmSync(directory, { recursive: true, force: true })
  }
})

test('actual sliding windows share the CDN quota, isolate main-site quota and release cancelled waiters', async () => {
  let now = 0
  const timers = []
  const policy = load('sourceRuntime/SourceRequestPolicy.ets', { '@kit.ArkTS': { url: { URL } } }, {
    Date: { now: () => now }, setTimeout: (fn, delay) => { timers.push({ fn, due: now + delay }) },
  })
  const flush = async () => { for (let i = 0; i < 12; i++) await Promise.resolve() }
  const advance = async time => {
    now = time
    for (const timer of timers.splice(0)) {
      if (timer.due <= now) timer.fn()
      else timers.push(timer)
    }
    await flush()
  }
  const id = [
    { group: 'main', permits: 10, periodMs: 10000, hosts: ['www.manhuagui.com'], setting: { key: 'mainSiteRatelimitPreference', maxPermits: 10 } },
    { group: 'images', permits: 4, periodMs: 1000, hosts: ['i.hamreus.com', 'cf.hamreus.com'], setting: { key: 'imgCDNRatelimitPreference', maxPermits: 10 } },
  ]
  policy.configureSourceRequestPolicy(id, { mainSiteRatelimitPreference: '1', imgCDNRatelimitPreference: '1' })
  const starts = []
  await policy.waitForSourceRequestSlot(id, 'https://i.hamreus.com/a')
  const image = policy.waitForSourceRequestSlot(id, 'https://cf.hamreus.com/b').then(() => starts.push(['cdn', now]))
  await policy.waitForSourceRequestSlot(id, 'https://www.manhuagui.com/a')
  const main = policy.waitForSourceRequestSlot(id, 'https://www.manhuagui.com/b').then(() => starts.push(['main', now]))
  await flush()
  assert.deepEqual(starts, [])
  await advance(1000); await image
  assert.deepEqual(starts, [['cdn', 1000]])
  let current = true
  const cancelled = policy.waitForSourceRequestSlot(id, 'https://cf.hamreus.com/c', () => current)
  const rejected = assert.rejects(cancelled, /source_request_cancelled/)
  await flush(); current = false
  const next = policy.waitForSourceRequestSlot(id, 'https://i.hamreus.com/d')
  await advance(2000); await rejected; await next
  await policy.waitForSourceRequestSlot(undefined, 'https://i.hamreus.com/e')
  await policy.waitForSourceRequestSlot(id, 'https://unrelated.example/a')
  await advance(10000); await main
  assert.deepEqual(starts, [['cdn', 1000], ['main', 10000]])

  const buondua = [{ group: 'main', permits: 10, periodMs: 1000, hosts: ['buondua.com'] }], buonStarts = []
  for (let i = 0; i < 10; i++) await policy.waitForSourceRequestSlot(buondua, `https://buondua.com/${i}`)
  const eleventh = policy.waitForSourceRequestSlot(buondua, 'https://buondua.com/11').then(() => buonStarts.push(now))
  await flush(); assert.deepEqual(buonStarts, [], 'BuonDua request 11 must wait for its own one-second window')
  // Only this source's exact main host is limited; its CDN and other sources do not share that quota.
  for (const [source, address] of [
    [undefined, 'https://buondua.com/a'], [id, 'https://buondua.com/a'],
    [buondua, 'https://cdn.buondua.com/a'], [buondua, 'https://www.buondua.com/a'],
    [buondua, 'https://buondua.com.evil.test/a'], [id, 'https://i.hamreus.com/independent'],
  ]) await policy.waitForSourceRequestSlot(source, address)
  await advance(10999); assert.deepEqual(buonStarts, [])
  await advance(11000); await eleventh; assert.deepEqual(buonStarts, [11000])

  for (let i = 0; i < 9; i++) await policy.waitForSourceRequestSlot(buondua, `https://buondua.com/fill-${i}`)
  let alive = true
  const abandoned = policy.waitForSourceRequestSlot(buondua, 'https://buondua.com/cancelled', () => alive)
  const cancellation = assert.rejects(abandoned, /source_request_cancelled/)
  await flush(); alive = false
  const follower = policy.waitForSourceRequestSlot(buondua, 'https://buondua.com/follower')
  await advance(12000); await cancellation; await follower
  let remainingStarted = 0
  const remaining = Promise.all(Array.from({ length: 9 }, (_, i) =>
    policy.waitForSourceRequestSlot(buondua, `https://buondua.com/remaining-${i}`).then(() => remainingStarted++)))
  await flush(); assert.equal(remainingStarted, 9, 'a cancelled waiter cannot consume one of the ten slots')
  await remaining

  const bili = [{ group: 'all', permits: 10, periodMs: 10000,
    setting: { key: 'RATE_LIMIT', windowValue: true, keepUntilRestart: true } }]
  policy.configureSourceRequestPolicy(bili, { RATE_LIMIT: '1/2' })
  await policy.waitForSourceRequestSlot(bili, 'https://www.bilimanga.net/top/lastupdate/1.html')
  policy.configureSourceRequestPolicy(bili, { RATE_LIMIT: '10/10' })
  let biliImageStarted = false
  const biliImage = policy.waitForSourceRequestSlot(bili, 'https://w.motiezw.com/img/page.avif')
    .then(() => { biliImageStarted = true })
  await policy.waitForSourceRequestSlot(undefined, 'https://w.motiezw.com/img/other.avif')
  await advance(13999)
  assert.equal(biliImageStarted, false)
  await advance(14000)
  await biliImage
  assert.equal(biliImageStarted, true)

  const host = load('sourceRuntime/SourceHostFeatures.ets')
  for (const operation of ['search', 'get_pages', 'get_image_request']) {
    const request = { operation, settings: { plain: true }, args: { value: 'unchanged' } }
    const enriched = JSON.parse(host.sourceRequestWithHostFeatures(JSON.stringify(request), false, false, true))
    assert(enriched.hostFeatures.includes('source_request_limits_v1'))
    assert.deepEqual(enriched.args, request.args); assert.deepEqual(enriched.settings, request.settings)
  }
})

test('source text survives persistence and session cloning, then rebuilds through the real image cache after cleanup', async () => {
  const { sourceTextPage } = load('model/SourceTextPageDescriptor.ets')
  const persistence = functions('model/LibraryPersistence.ets', ['assertPersistedObject', 'assertStringField',
    'assertNumberField', 'assertOptionalNumberField', 'assertOptionalStringField', 'assertValidPersistedPage',
    'assertValidPersistedChapter', 'persistPage', 'hydratePage', 'persistChapter', 'hydrateChapter'], { sourceTextPage })
  const spec = { template: 'dm5-chapter-comments', heading: '', paragraphs: ['甲: 原始评论 😀'] }
  const page = { id: 'text-page', comicId: 'comic', chapterId: 'chapter', index: 0,
    uri: '/cache/old.png', fileName: 'text.png', sortKey: '0', sourceText: spec }
  const restored = persistence.hydratePage(JSON.parse(JSON.stringify(persistence.persistPage(page))))
  const chapter = { id: 'chapter', comicId: 'comic', title: 'Chapter', index: 0, sourcePath: 'source:chapter',
    sortKey: '0', pages: [restored], pageCount: 1, createdAt: 1, updatedAt: 1, sourceSettingsFingerprint: 'a'.repeat(64) }
  const cold = persistence.hydrateChapter(JSON.parse(JSON.stringify(persistence.persistChapter(chapter))))
  assert.equal(cold.sourceSettingsFingerprint, chapter.sourceSettingsFingerprint)
  delete chapter.sourceSettingsFingerprint
  assert.equal(persistence.hydrateChapter(JSON.parse(JSON.stringify(persistence.persistChapter(chapter)))).sourceSettingsFingerprint, undefined)
  const session = require('./user_data_rdb_fixture.cjs').createRdbModelLoader(ts, {
    '@kit.ArkData': {}, '@kit.CoreFileKit': { fileIo: fs }, '@kit.ArkTS': {},
    '@kit.CryptoArchitectureKit': {}, '@kit.PerformanceAnalysisKit': {}, '@kit.BasicServicesKit': {},
    '@kit.LocalizationKit': { i18n: { System: { getSystemLocale: () => 'zh-CN' } }, intl: { Collator: Intl.Collator } },
    '../i18n/AppStrings': { AppStrings: { get: key => key } },
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn() {}, exception() {} } },
    '../sourceRuntime/SourceSubscriptionStorage': {}, '../sourceRuntime/SourceRuntimeRegistry': { sourceChapterOrderFor: () => undefined },
    '@reader-kit/core': require('./reader_cancellation_fixture.cjs')(ts),
    'libkoma_archive.so': {}, './SourceRequiredImageDecode': {}, './SourceTextOverlay': {},
  })('model/ReaderSessionStore')
  const config = session.cloneReaderSessionConfig(session.createReaderSessionConfigFromComic({ id: 'comic', title: 'Comic',
    chapters: [{ id: 'chapter', title: 'Chapter', pageCount: 1, pages: [restored] }] }, 'chapter'))
  assert.deepEqual(config.pageTextPages[0], spec)
  spec.paragraphs[0] = 'Changed outside the prepared session'
  assert.equal(config.pageTextPages[0].paragraphs[0], '甲: 原始评论 😀')
  const directory = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'koma-text-cache-'))
  const { cache } = fileCache(directory)
  try {
    let renders = 0
    const adapter = functions('model/ReaderPageSourceAdapter.ets', ['isLocalFileUri', 'isRemoteHttpUrl', 'readerPageIdAt',
      'createReaderPageRenderSourceWithOfflinePath', 'cacheSourceTextPageImage', 'fetchAndCacheReaderRemoteSource'], {
      ReaderPageRenderKind: { LOCAL_FILE_IMAGE: 'local', URI_PLACEHOLDER: 'placeholder' }, readerImageCacheStore: cache,
      maintainReaderImageCacheAfterWrite: async () => {},
      // Native glyph/PNG output is verified on 237; this test observes cache ownership and regeneration only.
      renderSourceTextPage: async () => { renders++; return Uint8Array.of(1, 2, 3, 4).buffer },
    })
    const source = adapter.createReaderPageRenderSourceWithOfflinePath(config, 0, '', false)
    const first = await adapter.fetchAndCacheReaderRemoteSource(source)
    assert(fs.existsSync(first)); assert.equal(renders, 1)
    assert.equal(await adapter.fetchAndCacheReaderRemoteSource(source), first); assert.equal(renders, 1)
    await adapter.fetchAndCacheReaderRemoteSource(source, undefined, true)
    assert.equal(renders, 2)
    await cache.clear(); assert.equal(fs.existsSync(first), false)
    const rebuilt = await adapter.fetchAndCacheReaderRemoteSource(source)
    assert(fs.existsSync(rebuilt)); assert.equal(renders, 3)
  } finally {
    await cache.clear()
    fs.rmSync(directory, { recursive: true, force: true })
  }
})
