const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.resolve(__dirname, '../entry/src/main/ets/readerTranslation/services')

function subject(file, owner, method, globals) {
  const source = fs.readFileSync(path.join(root, file + '.ets'), 'utf8')
  const tree = ts.createSourceFile(file, source, ts.ScriptTarget.Latest, true)
  const cls = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === owner)
  const members = (Array.isArray(method) ? method : [method]).map(name => {
    const member = cls?.members.find(node => node.name?.getText(tree) === name)
    assert.ok(member, owner + '.' + name)
    return member.getText(tree)
  })
  const code = ts.transpileModule(`class ${owner} { ${members.join('\n')} }; exports.subject = ${owner}`, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const out = {}
  new Function('exports', ...Object.keys(globals), code)(out, ...Object.values(globals))
  return out.subject
}

for (const owner of ['ToriiWholePageLiveEvaluationService', 'ComicTranslationLiveEvaluationService']) {
  test(`${owner} deletes an unfinished temporary page if closing fails`, () => {
    const actions = []; let failWrite = false, failClose = true
    const fileIo = { OpenMode: { READ_WRITE: 1, CREATE: 2, TRUNC: 4 }, openSync: () => ({ fd: 7 }),
      writeSync: (_fd, _data, options) => { if (failWrite) throw Error('write failed'); return options.length },
      closeSync: () => { actions.push('close'); if (failClose) throw Error('close failed') },
      unlinkSync: () => { actions.push('delete') } }
    const cls = subject(owner, owner, ['writeTempPage', 'deleteTempPage'], { fileIo, LIVE_EVALUATION_TEMP_PREFIX: 'fixture-' })
    const invoke = () => cls.writeTempPage({ cacheDir: '/cache' }, { pageIndex: 1 }, new Uint8Array(4), 10)
    assert.throws(invoke, /close failed/)
    assert.deepEqual(actions, ['close', 'delete'])
    actions.length = 0; failWrite = true
    assert.throws(invoke, /write failed/)
    assert.deepEqual(actions, ['close', 'delete'])
    actions.length = 0; failWrite = false; failClose = false
    assert.match(invoke(), /\.jpg$/)
    assert.deepEqual(actions, ['close'])
  })
}

for (const [file, owner, dimensionType, sizeConstant] of [
  ['ToriiWholePageRenderBackend', 'ToriiWholePageRenderBackend', 'ToriiPngDimensions', 'MAX_COMIC_RENDERED_PAGE_BYTES'],
]) {
  test(`${owner} releases the image source when pixel release fails`, async () => {
    const released = []
    const image = { PixelMapFormat: { RGBA_8888: 1 }, createImageSource: () => ({
      createPixelMap: async () => ({ getImageInfo: async () => ({ size: { width: 1, height: 1 } }),
        release: async () => { released.push('pixels'); throw Error('pixel release failed') } }),
      release: async () => { released.push('source') },
    }) }
    const cls = subject(file, owner, 'validatePng', { image, [dimensionType]: class {}, [sizeConstant]: 1000 })
    Object.assign(cls, { isPng: () => true, asciiAt: () => true, u32be: () => 1,
      exactBuffer: value => value.buffer })
    await assert.rejects(cls.validatePng(new Uint8Array(24), 1, 1), /pixel release failed/)
    assert.deepEqual(released, ['pixels', 'source'])
  })
}

test('Manga Translator UI releases the image source when pixel release fails', async () => {
  const released = []
  const image = { createImageSource: () => ({
    createPixelMap: async () => ({
      release: async () => { released.push('pixels'); throw Error('pixel release failed') },
    }),
    release: async () => { released.push('source') },
  }) }
  const pngSignature = [137, 80, 78, 71, 13, 10, 26, 10]
  const png = Buffer.alloc(24)
  png.set(pngSignature)
  png.write('IHDR', 12)
  png.writeUInt32BE(1, 16)
  png.writeUInt32BE(1, 20)
  const owner = 'MangaTranslatorUiWholePageBackend'
  const cls = subject(owner, owner, 'validatePng', {
    image, PNG_SIGNATURE: pngSignature, MAX_COMIC_RENDERED_PAGE_BYTES: 1000,
  })
  await assert.rejects(cls.validatePng(png.buffer, { imageWidth: 1, imageHeight: 1 }), /pixel release failed/)
  assert.deepEqual(released, ['pixels', 'source'])
})

test('region image payload releases its source when the encoder release fails', async () => {
  const released = []
  const image = { CropAndScaleStrategy: { CROP_FIRST: 1 }, createImageSource: () => ({
    getImageInfo: async () => ({ size: { width: 1, height: 1 } }),
    createPixelMap: async () => ({ release: async () => { released.push('pixels') } }),
    release: async () => { released.push('source') },
  }), createImagePacker: () => ({ packToData: async () => new Uint8Array([1]).buffer,
    release: async () => { released.push('packer'); throw Error('packer release failed') } }) }
  const cls = subject('ComicResponsesRegionImagePayload', 'ComicResponsesRegionImagePayload', 'build', { image,
    MAX_COMIC_REGION_CROP_BYTES: 1024, MAX_COMIC_REGION_CROP_TOTAL_BYTES: 1024,
    ComicResponsesRegionImage: class {}, util: { Base64Helper: class { encodeToStringSync() { return 'AA==' } } } })
  Object.assign(cls, { candidates: () => [{ blockIndex: 0 }], rect: () => ({ x: 0, y: 0, width: 1, height: 1 }),
    desiredSize: () => ({ width: 1, height: 1 }) })
  await assert.rejects(cls.build({ source: { imageFilePath: '/image', imageWidth: 1, imageHeight: 1 },
    document: { blocks: [{ blockId: 'one', polygon: [] }] } }), /packer release failed/)
  assert.deepEqual(released, ['pixels', 'packer', 'source'])
})

test('Torii normalization releases all owners and removes its temporary file after close fails', async () => {
  const released = []
  const image = { PixelMapFormat: { RGBA_8888: 1 }, createImageSource: () => ({
    getImageInfo: async () => ({ size: { width: 1, height: 1 } }),
    createPixelMap: async () => ({ getImageInfo: async () => ({ size: { width: 1, height: 1 } }),
      release: async () => { released.push('pixels') } }), release: async () => { released.push('source') },
  }), createImagePacker: () => ({ packToFile: async () => { throw Error('encode failed') },
    release: async () => { released.push('packer') } }) }
  const fileIo = { OpenMode: { READ_WRITE: 1, CREATE: 2, TRUNC: 4 }, openSync: () => ({ fd: 1 }),
    closeSync() { released.push('file'); throw Error('file close failed') } }
  const cls = subject('ToriiWholePageRenderBackend', 'ToriiWholePageRenderBackend', 'normalizeRenderedPng', { image, fileIo,
    MAX_TORII_NORMALIZE_PIXELS: 1000, util: { generateRandomUUID: () => 'test' } })
  Object.assign(cls, { exactBuffer: value => value.buffer, removeFile: () => { released.push('remove') } })
  await assert.rejects(cls.normalizeRenderedPng({ cacheDir: '/cache' }, { mimeType: 'image/jpeg', bytes: new Uint8Array([1]) }, 1, 1),
    /file close failed/)
  assert.deepEqual(released, ['file', 'packer', 'pixels', 'source', 'remove'])
})

test('local translation render releases its owners after the output file close fails', async () => {
  const released = []
  const pixelMap = { release: async () => { released.push('pixels') } }
  const image = { PixelMapFormat: { RGBA_8888: 1 }, createImageSource: () => ({
    createPixelMap: async () => pixelMap, release: async () => { released.push('source') },
  }), createImagePacker: () => ({ packToFile: async () => { throw Error('encode failed') },
    release: async () => { released.push('packer') } }) }
  const fileIo = { OpenMode: { READ_WRITE: 1, CREATE: 2, TRUNC: 4 }, openSync: () => ({ fd: 1 }),
    closeSync() { released.push('file'); throw Error('file close failed') } }
  const cls = subject('ComicLocalVisualBackend', 'ComicLocalVisualBackend', 'render', { image, fileIo,
    ComicVisualTranslationContract: { validateStagedRenderRequest() {} }, LOCAL_MAX_RENDER_PIXELS: 100,
    COMIC_RENDERED_PAGE_CACHE_DIRECTORY_NAME: 'rendered', util: { generateRandomUUID: () => 'test' },
    DiagnosticLogger: { info() {}, warn() {} }, LOCAL_VERTICAL_CONTAINER_CANDIDATE_LAYOUT_PROFILE_ID: 'vertical',
    LOCAL_PAGE_OUTLIER_LAYOUT_PROFILE_ID: 'outlier', drawing: { Canvas: class {} },
    LocalSourceTreatmentSummary: class { constructor() { this.callCount = 0 } add() {} },
  })
  const plan = { block: { blockId: 'block', polygon: [] }, translatedText: 'translated' }
  Object.assign(cls, { sha256Text: () => 'hash', ensureDir() {}, removeFile() { released.push('remove') },
    renderPlans: () => [plan], bounds: () => ({}), sourceTreatmentRect: () => ({}), sampleFillStyle: async () => ({}),
    verticalPageFontCap: () => 1, horizontalPageFontCap: () => 1, resolvedRenderTextRect: async () => ({}),
    bubbleRenderGroups: () => [{ memberIndexes: [], plan, textRect: {}, fill: {} }], validateBlockLayout() {},
    horizontalVerticalOffset: async () => 0, eraseSourceRegions: async () => ({ callCount: 0 }),
    drawBlock: () => ({}), recordedLayout: () => ({}),
  })
  const backend = new cls()
  Object.assign(backend, { context: { cacheDir: '/cache' }, validateTemplate() {}, takeTreatmentMask: () => null,
    sourceMasker: null, sourceInpainter: null, recordingSink: null })
  await assert.rejects(backend.render({ source: { imageWidth: 1, imageHeight: 1, imageFilePath: '/image', imageHash: 'hash' },
    identity: { cacheKey: () => 'key' }, translations: { blocks: [], targetLanguage: 'en' }, document: { blocks: [] },
    renderProfile: { layoutProfileId: 'normal' } }), /file close failed/)
  assert.deepEqual(released, ['remove', 'file', 'packer', 'pixels', 'source'])
})
