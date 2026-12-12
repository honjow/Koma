const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ||
  '/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript')
const root = path.join(__dirname, '../entry/src/main/ets')
const crop = require('../third_party/reader-kit/tests/load-core.cjs')('ReaderPageCropBounds')

test('successful model install is not reported as failed when its toast throws', async () => {
  const input = fs.readFileSync(path.join(root, 'components/ReaderSuperResolutionModelsContent.ets'), 'utf8')
    .replace('export struct ReaderSuperResolutionModelsContent', 'export class ReaderSuperResolutionModelsContent')
  const tree = ts.createSourceFile('models.ts', input, ts.ScriptTarget.Latest, true)
  const owner = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'ReaderSuperResolutionModelsContent')
  const methods = ['toast', 'downloadModel'].map(name => owner.members.find(node => node.name?.text === name).getText(tree)).join('\n')
  const js = ts.transpileModule(`export class Subject { ${methods} }`, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const exports = {}, prompts = [], installed = []
  new Function('exports', 'ReaderSuperResolutionModelService', 'ReaderSuperResolutionModel', '$r', 'komaToastOptions', 'DiagnosticLogger', js)(
    exports, { canUseInReader: () => true, install: async (_ctx, id) => installed.push(id) }, { NONE: 'none' },
    key => key, value => value, { warn() {} })
  const host = new exports.Subject(), state = { definition: { id: 'model', systemModel: false }, installed: false,
    downloading: false, remainingDownloadBytes: 50 }
  let notifications = 0
  Object.assign(host, { lifetime: 1, active: true, manageFilesOnly: true, preferences: {}, context: () => ({}),
    notifyModelsChanged: () => { notifications++ }, getUIContext: () => ({ getPromptAction: () => ({
      showToast(options) { prompts.push(options.message); throw Error('toast unavailable') },
    }) }) })
  await assert.doesNotReject(host.downloadModel(state))
  assert.deepEqual(installed, ['model'])
  assert.equal(state.installed, true)
  assert.equal(state.downloading, false)
  assert.equal(state.remainingDownloadBytes, 0)
  assert.equal(notifications, 1)
  assert.deepEqual(prompts, ['app.string.settings_reader_super_resolution_model_downloaded'])
})

function borderedPage(background) {
  const pixels = new Uint8Array(100 * 100 * 4)
  for (let y = 0; y < 100; y++) for (let x = 0; x < 100; x++) {
    const edge = x < 12 || x >= 88 || y < 12 || y >= 88
    pixels.set(edge ? [background, background, background, 255] : [100, 0, 0, 255], (y * 100 + x) * 4)
  }
  return pixels
}

test('adopted strengths preserve uncertain/blank pages and distinguish a real gray margin', () => {
  const detector = crop.ReaderPageCropDetector
  const gray = borderedPage(210)
  assert.equal(detector.detect(100, 100, 400, gray, 100, 100, 'conservative').applied(), false)
  assert.equal(detector.detect(100, 100, 400, gray, 100, 100, 'standard').applied(), false)
  const strong = detector.detect(100, 100, 400, gray, 100, 100, 'strong')
  assert.deepEqual([strong.left, strong.top, strong.right, strong.bottom], [.12, .12, .12, .12])
  const white = new Uint8Array(100 * 100 * 4).fill(255)
  for (const strength of ['conservative', 'standard', 'strong']) {
    assert.equal(detector.detect(100, 100, 400, white, 100, 100, strength).applied(), false)
    assert.equal(detector.detect(100, 100, 1, gray, 100, 100, strength).applied(), false)
  }
  assert.equal(detector.normalizeStrength('invalid'), 'standard')
})

test('automatic model input follows the actual page area when layouts change', () => {
  const load = require('../third_party/reader-kit/tests/load-core.cjs')
  const { ReaderPage, ReaderUnitKey } = load('ReaderContent')
  const display = load('ReaderDisplayMap')
  const paged = load('ReaderPagedSession')
  const { ReaderSnapshot } = load('ReaderSession')
  const code = fs.readFileSync(path.join(root, 'readerLab/KomaReaderSuperResolutionViewport.ets'), 'utf8')
  const subject = {}
  new Function('exports', 'require', ts.transpileModule(code, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  }).outputText)(subject, () => ({ ...display, ...paged }))
  const unit = new ReaderUnitKey('test', 'book', 'chapter')
  const frame = (index, width, height, fragment = 'whole') => {
    const page = new ReaderPage(unit, String(index), index)
    Object.assign(page, { width, height })
    const snapshot = new ReaderSnapshot()
    snapshot.page = page
    return new paged.ReaderPagedFrame(index, new display.ReaderDisplayPart(unit, page.key, index, fragment), snapshot)
  }
  const narrow = frame(0, 600, 1200), wide = frame(1, 900, 1200)
  const policy = new display.ReaderDisplayPolicy()
  const width = (w, h, frames, part = narrow) =>
    new subject.KomaReaderSuperResolutionViewport(w, h, policy, 0.8, 20).targetWidth(part.asset.page, frames)
  assert.equal(width(1260, 2720, [narrow]), 1260)
  assert.equal(width(1260, 1200, [narrow]), 600)
  policy.layout = 'spread'
  assert.equal(width(1500, 1600, [narrow, wide]), 600)
  assert.equal(width(1500, 1600, [narrow, wide], wide), 900)
  policy.spreadLayout = 'split'
  assert.equal(width(1500, 1600, [narrow, wide]), 740)
  assert.equal(width(1500, 1600, [narrow]), 800)
  policy.layout = 'single'
  const half = frame(2, 1600, 1200, 'left')
  assert.equal(width(800, 1400, [half], half), 1600)
  policy.layout = 'continuous'
  assert.equal(width(1260, 2720, [], narrow), 1008)
  assert.equal(width(0, 2720, [], narrow), 0)
})

// Huawei PixelMap.readPixelsToBuffer exports no allocation padding. This runs
// the real production processing method with an aligned native PixelMap and a
// packed exported buffer: the 197 short_rgba_buffer counterexample.
test('native super resolution receives packed RGBA stride even when PixelMap allocation is aligned',async()=>{
  const relative='model/ReaderSuperResolutionService.ets'
  const source=process.env.KOMA_RGBA_BEFORE==='1'
    ? require('node:child_process').execFileSync('git',['show','85eac652:entry/src/main/ets/'+relative],{encoding:'utf8'})
    : fs.readFileSync(path.join(root,relative),'utf8')
  const payload=Uint8Array.from({length:24},(_,i)=>i),received=[],released=[];let failPackerRelease=false
  const pixel={getImageInfo:async()=>({size:{width:2,height:3},stride:16}),getPixelBytesNumber:()=>24,
    readPixelsToBuffer:async buffer=>new Uint8Array(buffer).set(payload),release:async()=>released.push('pixel')}
  const imports={
    '@kit.ImageKit':{image:{PixelMapFormat:{RGBA_8888:1},
      createImageSource:()=>({getImageInfo:async()=>({size:{width:2,height:3}}),createPixelMap:async()=>pixel,release:async()=>released.push('source')}),
      createPixelMap:async()=>({release:async()=>released.push('output')}),
      createImagePacker:()=>({packToFile:async()=>{},release:async()=>{released.push('packer');if(failPackerRelease)throw Error('packer release failed')}})}},
    '@kit.CoreFileKit':{fileIo:{OpenMode:{READ_WRITE:1,CREATE:2,TRUNC:4},openSync:()=>({fd:1}),closeSync(){},renameSync(){}}},
    '../state/ReaderModeState':{READER_SUPER_RESOLUTION_MAX_SOURCE_HEIGHT:8000},
    '../diagnostics/DiagnosticLogger':{DiagnosticLogger:{info(){},warn(){}}},
    './ReaderProcessingDiagnostics':{readerProcessingOwnerHash:()=>'',readerSuperResolutionFailureCode:()=> 'unclassified'},
    './ReaderSuperResolutionModelService':{ReaderSuperResolutionModelService:{pathsIfReady:async()=>({paramPath:'param',modelPath:'bin'})}},
    './ReaderNativeSuperResolution':{ReaderNativeSuperResolution:{async upscaleRgba(pixels,width,height,stride){
      received.push({width,height,stride,pixels:new Uint8Array(pixels)})
      if(pixels.byteLength<stride*height)throw Error('RGBA buffer is smaller than stride times height')
      return{pixels:new ArrayBuffer(96),backend:'cpu',modelLoadMs:0,inferenceMs:1,tileCount:1}
    }}},
  }
  const exports={}
  new Function('exports','require','setTimeout',ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText)
    (exports,name=>imports[name]??{},()=>0)
  const service=exports.ReaderSuperResolutionService
  Object.assign(service,{ensureTaskActive(){},nnrtModelPath:()=>null,nativeConfig:()=>({}),removeIfExists(){},writeBackendMetadata(){},fileSize:()=>96,pruneToLimit:async()=>{},displayUri:path=>path})
  const result=await service.processNow({},'source','key','output',2000,'photo','auto',{requestId:1,owners:new Set(['case'])})
  assert.equal(received.length,1);assert.equal(received[0].stride,8)
  assert.deepEqual(received[0].pixels,payload);assert.equal(result.applied,true)
  assert.deepEqual(released.sort(),['output','packer','pixel','source'])
  released.length=0;failPackerRelease=true
  await assert.rejects(service.processNow({},'source','key','output',2000,'photo','auto',{requestId:2,owners:new Set(['case'])}),/packer release failed/)
  assert.deepEqual(released.sort(),['output','packer','pixel','source'])
})

function cropFileTask(source,image) {
  const tree=ts.createSourceFile('crop-file',source,ts.ScriptTarget.Latest,true)
  const fn=tree.statements.find(n=>ts.isFunctionDeclaration(n)&&['detectReaderPageCropFile','detectReaderFileCrop'].includes(n.name?.text))
  const js=ts.transpileModule(fn.getText(tree).replace('@Concurrent',''),{compilerOptions:{target:ts.ScriptTarget.ES2020}}).outputText
  return new Function('image','ReaderPageCropDetector','ReaderPageCropBounds',js+';return '+fn.name.text+';')(image,crop.ReaderPageCropDetector,crop.ReaderPageCropBounds)
}

function superResolutionSubject(imports) {
  function load(relative) {
    const mod = {}
    const code = ts.transpileModule(fs.readFileSync(path.join(root, 'model', relative + '.ets'), 'utf8'),
      { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText
    new Function('exports', 'require', code)(mod, name =>
      name === './ReaderSuperResolutionCache' ? load('ReaderSuperResolutionCache') :
        imports[name] ?? (name === './ReaderSuperResolutionModelService' ?
          { ReaderSuperResolutionModelService: { canUseInReader: () => true } } : {}))
    return mod
  }
  return load('ReaderSuperResolutionService').ReaderSuperResolutionService
}

test('automatic prescaling caps the source width and shares the full-size cache only when the input fits', async () => {
  const auto = -1
  const width = 850
  const service = superResolutionSubject({
    '../state/ReaderModeState': { READER_SUPER_RESOLUTION_AUTO_INPUT: auto,
      ReaderSuperResolutionModel: { NONE: 'none', SYSTEM_CORE_VISION: 'system' } },
    '@kit.ImageKit': { image: { createImageSource: () => ({
      getImageInfo: async () => ({ size: { width, height: 1200 } }), release: async () => {},
    }) } },
    './ReaderSuperResolutionModelRegistry': { ReaderSuperResolutionModelRegistry: { find: () => ({}) } },
    './ReaderSuperResolutionModelService': { ReaderSuperResolutionModelService: {
      systemSuperResolutionSupported: () => true, canUseInReader: () => true,
    } },
    './ReaderImageFileIdentity': { readerImageFileSha256: async () => 'same-page' },
    './ReaderProcessingDiagnostics': { readerProcessingOwnerHash: () => '' },
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { info() {} } },
  })
  Object.assign(service, {
    fileStat: () => ({ size: 123 }), fileSize: () => 42, outputPath: (_ctx, key) => key,
    touch() {}, displayUri: path => path, readBackendMetadata: () => '',
  })
  for (const pageWidth of [0, width, 1320, 660]) {
    const ratio = service.inputRatio(width, auto, pageWidth)
    assert.equal(Math.round(width * ratio), pageWidth === 660 ? 660 : width)
  }
  assert.equal(service.inputRatio(width, 70, 660), 0.7)
  for (const model of ['system', 'photo']) {
    const output = async (percent, pageWidth) => (await service.process({}, 'src', 'page', model, 'auto', 2000,
      undefined, '', undefined, undefined, percent, pageWidth)).filePath
    const full = await output(100, 1320)
    assert.equal(await output(auto, 1320), full)
    assert.equal(await output(auto, 850), full)
    assert.equal(await output(auto, 0), full)
    const narrow = await output(auto, 660)
    assert.notEqual(narrow, full)
    assert.notEqual(narrow, await output(auto, 600))
  }
})

test('cached enhancement releases both image sources when the first release fails', async () => {
  const released = []
  const service = superResolutionSubject({
    '../state/ReaderModeState': { ReaderSuperResolutionModel: { NONE: 'none', SYSTEM_CORE_VISION: 'system' } },
    '@kit.ImageKit': { image: { createImageSource: path => ({ getImageInfo: async () => ({ size: { width: 8, height: 8 } }),
      release: async () => { released.push(path); if (path === '/source') throw Error('source release failed') } }) } },
    './ReaderSuperResolutionModelRegistry': { ReaderSuperResolutionModelRegistry: { find: () => ({}) } },
    './ReaderSuperResolutionModelService': { ReaderSuperResolutionModelService: {
      systemSuperResolutionSupported: () => true, canUseInReader: () => true,
    } },
    './ReaderImageFileIdentity': { readerImageFileSha256: async () => 'hash' },
    './ReaderProcessingDiagnostics': { readerProcessingOwnerHash: () => '' },
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { info() {}, warn() {} } },
  })
  Object.assign(service, { fileStat: () => ({ size: 123 }), fileSize: () => 42, outputPath: () => '/cached',
    releaseOwner() {}, touch() {}, displayUri: value => value, readBackendMetadata: () => '' })
  await assert.rejects(service.process({}, '/source', 'page', 'system', 'auto', 2000), /source release failed/)
  assert.deepEqual(released, ['/source', '/cached'])
})

test('a work can enhance with the global switch off and invalid recipes never reach cache/native work', async () => {
  const readMode={superResolutionEnabled:false,superResolutionModel:'global',superResolutionBackend:'cpu',superResolutionMaxHeight:4000}
  let release,started,current=true,activeModel='photo',cacheReads=0,proAccess=true
  const imports={
    '../state/ReaderModeState':{connectReaderModeState:()=>readMode,ReaderSuperResolutionModel:{NONE:'none',SYSTEM_CORE_VISION:'system'},READER_SUPER_RESOLUTION_MAX_SOURCE_HEIGHT:8000},
    './ReaderSuperResolutionModelRegistry':{ReaderSuperResolutionModelRegistry:{find:()=>({})}},
    './ReaderSuperResolutionModelService':{ReaderSuperResolutionModelService:{canUseInReader:()=>proAccess}},
    './ReaderImageFileIdentity':{readerImageFileSha256:()=>new Promise(resolve=>{release=resolve;started()})},
    '../diagnostics/DiagnosticLogger':{DiagnosticLogger:{info(){},warn(){}}},
    './ReaderProcessingDiagnostics':{readerProcessingOwnerHash:()=>''},
    '@kit.ImageKit':{image:{createImageSource:()=>({getImageInfo:async()=>({size:{width:2,height:3}}),release:async()=>{}})}},
  }
  const service=superResolutionSubject(imports)
  Object.assign(service,{fileStat:()=>({size:123}),releaseOwner(){},pipelineVersion:()=> 'pipeline',
    outputPath(_context,identity){
      cacheReads++
      assert.ok(identity.includes('|photo|page|123|verified-content|maxHeight=2000|backend=auto'))
      return '/cache/output'
    },
    fileSize:()=>42,touch(){},readBackendMetadata:()=> 'cpu'})
  const begin=async()=>{
    const ready=new Promise(resolve=>{started=resolve})
    const request=service.process({},'/source','page','photo','auto',2000,()=>{},'owner',()=>0,
      ()=>current&&activeModel==='photo')
    await ready;return {request}
  }
  const cancelled=await begin();current=false;release('verified-content')
  assert.equal((await cancelled.request).reason,'cancelled');assert.equal(cacheReads,0)
  current=true
  const changed=await begin();activeModel='art';release('verified-content')
  assert.equal((await changed.request).reason,'cancelled');assert.equal(cacheReads,0)
  activeModel='photo'
  const valid=await begin();release('verified-content')
  const result=await valid.request
  assert.equal(result.applied,true);assert.equal(result.reason,'cache_hit:cpu');assert.equal(cacheReads,1)
  const expired=await begin();proAccess=false;release('verified-content')
  assert.equal((await expired.request).reason,'cancelled');assert.equal(cacheReads,1)
  assert.equal((await service.process({},'/source','page','photo','auto',2000)).reason,'cancelled')
  assert.equal(cacheReads,1)
})

test('a newly selected page runs ahead of the old foreground and queued lookahead', async () => {
  const service = superResolutionSubject({
    '../state/ReaderModeState': {
      ReaderSuperResolutionModel: { NONE: 'none', SYSTEM_CORE_VISION: 'system' },
    },
    './ReaderSuperResolutionModelRegistry': { ReaderSuperResolutionModelRegistry: { find: () => ({}) } },
    './ReaderImageFileIdentity': { readerImageFileSha256: async source => source },
    './ReaderNativeSuperResolution': { ReaderNativeSuperResolution: { setRequestActive() {} } },
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { info() {}, warn() {} } },
    './ReaderProcessingDiagnostics': { readerProcessingOwnerHash: () => '' },
  })
  const started = []
  const running = new Map()
  Object.assign(service, {
    fileStat: () => ({ size: 123 }), fileSize: () => 0, pipelineVersion: () => 'pipeline',
    outputPath: (_context, identity) => identity,
    processNow: (_context, _path, key, _output, _height, _model, _backend, task) =>
      new Promise(resolve => {
        started.push(key)
        running.set(key, () => resolve({ reason: task.superseded ? 'superseded' : 'complete' }))
      }),
  })
  const turn = () => new Promise(resolve => setImmediate(resolve))
  const process = (key, priority) => service.process({}, key, key, 'photo', 'auto', 2000, () => {}, key, () => priority)
  const previous = process('previous', 0)
  const lookahead = process('lookahead', 1)
  const selected = process('selected', 1)
  await turn()
  assert.deepEqual(started, ['previous'])
  service.updateOwnerPriority('selected', 0)
  service.updateOwnerPriority('previous', 1)
  running.get('previous')()
  assert.equal((await previous).reason, 'superseded')
  await turn()
  assert.deepEqual(started, ['previous', 'selected'])
  running.get('selected')()
  await selected
  await turn()
  assert.deepEqual(started, ['previous', 'selected', 'lookahead'])
  running.get('lookahead')()
  await lookahead
})

test('super-resolution cache eviction keeps the newly published file and leaves in-flight scratch alone during stats', async () => {
  const cacheDir = '/cache/reader-super-resolution-cache'
  const files = new Map([
    ['kept.jpg', { size: 160 * 1024 * 1024, mtime: 1 }],
    ['kept.jpg.backend', { size: 6, mtime: 1 }],
    ['old.jpg', { size: 120 * 1024 * 1024, mtime: 2 }],
    ['old.jpg.backend', { size: 6, mtime: 2 }],
    ['new.jpg', { size: 10 * 1024 * 1024, mtime: 3 }],
    ['abandoned.jpg.part', { size: 3, mtime: 4 }],
  ])
  const leaf = file => file.slice(cacheDir.length + 1)
  const service = superResolutionSubject({
    '../state/ReaderModeState': { READER_SUPER_RESOLUTION_MAX_SOURCE_HEIGHT: 8000 },
    './CacheStat': { CacheStat: class { count = 0; bytes = 0 } },
    '@kit.CoreFileKit': { fileIo: {
      accessSync: directory => directory === cacheDir,
      listFileSync: () => [...files.keys()],
      statSync: file => files.get(leaf(file)),
      unlinkSync: file => files.delete(leaf(file)),
    } },
    '@kit.ArkTS': { taskpool: { execute: async (task, ...args) => task(...args) } },
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn() {} } },
  })
  const context = { cacheDir: '/cache' }
  assert.equal((await service.stat(context)).count, 3)
  assert.equal(files.has('abandoned.jpg.part'), true)
  await service.pruneToLimit(context, cacheDir + '/kept.jpg')
  assert.deepEqual([...files.keys()], ['kept.jpg', 'kept.jpg.backend', 'new.jpg'])
})

test('packed PixelMap export keeps real border detection and translation-region native input valid',async()=>{
  const get=relative=>process.env.KOMA_RGBA_CONSUMERS_BEFORE==='1'
    ? require('node:child_process').execFileSync('git',['show','440c014f:entry/src/main/ets/'+relative],{encoding:'utf8'})
    :fs.readFileSync(path.join(root,relative),'utf8')
  const payload=borderedPage(210),released=[]
  const pixel={getImageInfo:async()=>({size:{width:100,height:100},stride:512}),getPixelBytesNumber:()=>payload.byteLength,
    readPixelsToBuffer:async buffer=>new Uint8Array(buffer).set(payload),release:async()=>released.push('pixel')}
  const task=cropFileTask(process.env.KOMA_RGBA_CONSUMERS_BEFORE==='1' ? get('model/ReaderPageCropService.ets') : fs.readFileSync(path.join(__dirname,'../third_party/reader-kit/reader-ui/src/main/ets/ReaderFileCropService.ets'),'utf8'),{PixelMapFormat:{RGBA_8888:1},createImageSource:()=>({
    getImageInfo:async()=>({size:{width:100,height:100}}),createPixelMap:async()=>pixel,release:async()=>released.push('source')})})
  const bounds=crop.ReaderPageCropBounds.parse(await task('file','strong'));assert.equal(bounds.applied(),true)
  assert.deepEqual([bounds.left,bounds.top,bounds.right,bounds.bottom],[.12,.12,.12,.12]);assert.deepEqual(released,['pixel','source'])
  const exports={},calls=[],binding={},events=[]
  const compile = file => new Function('exports','require',ts.transpileModule(get(file),
    {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText)
  const native = {
    setInteractionPaused(busy){events.push(busy)},
    async detectComicRegions(pixels,width,height,stride){
      events.push('detect')
      calls.push({width,height,stride})
      assert.deepEqual(new Uint8Array(pixels),payload)
      return {regions:[],backend:'cpu',modelLoadMs:0,inferenceMs:0}
    }
  }
  compile('model/ReaderEnhancementRuntime.ets')(binding, name => {
    assert.equal(name, 'libreader_enhancement.so')
    return {get default(){ events.push('access');return native }}
  })
  compile('readerTranslation/services/ComicNativeRegionDetector.ets')(exports,
    name => name === '../../model/ReaderEnhancementRuntime' ? binding : {})
  for (const busy of [true, false, true]) binding.pauseReaderEnhancement(busy)
  assert.deepEqual(events, [])
  const result=await new exports.ComicNcnnLocalRegionDetector('param','bin').detect(pixel)
  binding.pauseReaderEnhancement(false)
  assert.deepEqual(events, ['access', true, 'detect', false])
  assert.deepEqual(calls,[{width:100,height:100,stride:400}]);assert.equal(result.backend,'cpu')
})
