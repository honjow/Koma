const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.resolve(__dirname, '../entry/src/main/ets/model')

function worker(file, name, globals) {
  const source = fs.readFileSync(path.join(root, file + '.ets'), 'utf8')
  const tree = ts.createSourceFile(file, source, ts.ScriptTarget.Latest, true)
  const declaration = tree.statements.find(node => ts.isFunctionDeclaration(node) && node.name?.text === name)
  assert.ok(declaration, name)
  const code = ts.transpileModule(declaration.getText(tree).replace(/@Concurrent\s*/g, '').replace(/^export\s+/, '') +
    `\nexports.worker = ${name}`, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText
  if (globals.cryptoFramework) {
    const sha = ts.transpileModule(fs.readFileSync(path.join(root, '../Sha256.ets'), 'utf8'), {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
    }).outputText
    new Function('exports', 'require', sha)(globals, () => ({ cryptoFramework: globals.cryptoFramework }))
  }
  const out = {}
  new Function('exports', ...Object.keys(globals), code)(out, ...Object.values(globals))
  return out.worker
}

function imageFixture(events, fail) {
  const release = name => async () => { events.push(name); if (fail === name) throw Error(name + ' release failed') }
  return {
    PixelMapFormat: { RGBA_8888: 1 }, AlphaType: { PREMUL: 1, UNPREMUL: 2 },
    createImageSource: () => ({ getImageInfo: async () => ({ size: { width: 1, height: 2 } }),
      getFrameCount: async () => 1, createPixelMap: async () => ({ getImageInfo: async () => ({ size: { width: 1, height: 2 }, alphaType: 2 }),
        readPixelsToBuffer: async () => {}, crop: async () => {}, release: release('decoded') }), release: release('source') }),
    createPixelMap: async () => ({ release: release('output') }),
    createImagePacker: () => ({ packToData: async () => new ArrayBuffer(1), release: release('packer') }),
  }
}

for (const kind of ['banner', 'required', 'source-processor', 'plugin', 'avif']) {
  test(`${kind} releases every acquired owner after a cleanup failure`, async () => {
    const events = [], fail = kind === 'avif' ? 'decoded' : 'packer'
    const image = imageFixture(events, fail)
    const digest = { createMd: () => ({ updateSync() {}, digestSync: () => ({ data: Uint8Array.of(0) }) }) }
    let run, expected
    if (kind === 'banner') {
      const fileIo = { OpenMode: { READ_ONLY: 0 }, openSync: () => ({ fd: 1 }), statSync: () => ({ size: 1 }),
        readSync: () => 1, closeSync() {} }
      run = () => worker('ImageBannerService', 'sourceBannerProcessedBytes', { image, fileIo, cryptoFramework: digest,
        SourceBannerImageReader: class {}, ImageBannerDetector: { detect: async () => ({ top: 1, bottom: 0 }) } })(
        '/image', JSON.stringify([{ rule: {}, mode: '0' }]), '00')
      expected = ['packer', 'decoded', 'source']
    } else if (kind === 'required' || kind === 'source-processor') {
      const common = { image, inflateSourceGzip: async b => b, restoreJmStripePixels: b => b,
        imagePluginStraightAlpha() {}, downloadImageExtension: () => 'png',
        imagePluginNative: { runImageProcessor: () => ({ ok: true, changed: true, pixels: new ArrayBuffer(8), width: 1, height: 2 }) },
        SOURCE_REQUIRED_IMAGE_INPUT_MAX_BYTES: 1024, SOURCE_REQUIRED_IMAGE_OUTPUT_MAX_BYTES: 1024 }
      if (kind === 'required') {
        run = () => worker('SourceRequiredImageDecodeWorker', 'requiredDecodeTask', common)(new Uint8Array([1]).buffer, 4)
        expected = ['packer', 'output', 'decoded', 'source']
      } else {
        run = () => worker('SourceRequiredImageDecodeWorker', 'sourceImageProcessorTask', common)(
          new Uint8Array([1]).buffer, new Uint8Array([1]), '', '{}')
        expected = ['decoded', 'packer', 'output', 'source']
      }
    } else if (kind === 'plugin') {
      const fsMock = { OpenMode: { READ_ONLY: 0 }, WhenceType: { SEEK_SET: 0 }, openSync: () => ({ fd: 1 }),
        lseek() {}, closeSync() { events.push('file') } }
      run = () => worker('ImagePluginService', 'processImagePlugins', { image, fs: fsMock, imageFileContentHash: () => 'hash',
        systemDateTime: { TimeType: { STARTUP: 1 }, getUptime: () => 0 }, hiTraceMeter: { traceByValue() {} },
        imagePluginStraightAlpha() {}, util: { Base64Helper: class { decodeSync() { return Uint8Array.of(1) } } },
        cryptoFramework: digest, imagePluginNative: { runImageProcessor: () => ({ ok: true, changed: true,
          pixels: new ArrayBuffer(8), width: 1, height: 2 }) } })(
        '/image', [{ moduleBase64: 'AA==', moduleSha256: '00', configuration: '{}' }], 'hash')
      expected = ['decoded', 'source', 'packer', 'output', 'file']
    } else {
      run = () => worker('ReaderAvifDisplayWorker', 'prepareReaderAvifTask', { image })('/image', 'hash')
      expected = ['decoded', 'source']
    }
    await assert.rejects(run(), new RegExp(fail + ' release failed'), kind)
    assert.deepEqual(events, expected, kind)
  })
}
