const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const ts = require(process.env.KOMA_TYPESCRIPT ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.join(__dirname, '../entry/src/main/ets/diagnostics')

function runtime(overrides = {}) {
  const files = new Map(), modules = new Map(), emitted = []
  let failWrites = false
  const io = {
    OpenMode: { READ_WRITE: 1, CREATE: 2, APPEND: 4, TRUNC: 8 },
    mkdirSync() {}, accessSync: name => files.has(name),
    openSync(name, flags=0) {
      if (!files.has(name) || (flags & io.OpenMode.TRUNC)) files.set(name, '')
      return { fd: name }
    },
    closeSync() {},
    writeSync(name, value) { if (failWrites) throw Error('disk full'); files.set(name, files.get(name) + value) },
    listFileSync: dir => [...files.keys()].filter(name => name.startsWith(dir + '/')).map(name => name.slice(dir.length + 1)),
    readTextSync: name => files.get(name) || '',
    statSync: name => ({ size: Buffer.byteLength(files.get(name) || '') }),
    unlinkSync: name => files.delete(name),
  }
  function load(name, parent = root) {
    if (Object.prototype.hasOwnProperty.call(overrides,name)) return overrides[name]
    if (name === '@kit.CoreFileKit') return { fileIo: io, fileUri: { getUriFromPath: value => 'file://' + value } }
    if (name === '@kit.PerformanceAnalysisKit') return { hilog: new Proxy({}, { get: () => (...args) => emitted.push(args) }) }
    if (name === '@kit.AbilityKit') return {}
    if (name.endsWith('/AppStrings')) return { AppStrings: { get: key => key, format: key => key } }
    if (name === './NativeSourceRuntime') return { NativeSourceRuntime: {} }
    const file = path.resolve(parent, name + '.ets')
    if (modules.has(file)) return modules.get(file)
    const exports = {}
    modules.set(file, exports)
    vm.runInNewContext(ts.transpileModule(fs.readFileSync(file, 'utf8'), {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
    }).outputText, { exports, require: id => load(id, path.dirname(file)), Date, console, Map })
    return exports
  }
  return { load, files, emitted, io, failWrites: () => { failWrites = true } }
}

test('redacts whole headers, credentials, URLs and private paths before truncation', () => {
  const { DiagnosticsRedactor: redactor } = runtime().load('DiagnosticsRedactor')
  const input = 'Cookie: sid=secretA; token=secretB\nAuthorization: Basic secretC\n' +
    'Bearer secretD https://user:secretE@example.org/book/Title?key=secretF ' +
    'password="my secret G" {"api_key":"secretH"} /data/storage/el2/Title /Users/me/Title me@example.org'
  const result = redactor.sanitizeString(input)
  for (const secret of ['secretA','secretB','secretC','secretD','secretE','secretF','secret G','secretH','Title','me@example.org'])
    assert.equal(result.includes(secret), false, secret)
  assert.equal(redactor.sanitizeString('<html>secret</html>'), '<omitted>')
  assert.equal(redactor.sanitizeString('requestBody=secret'), '<omitted>')
  assert.equal(redactor.sanitizeString('x'.repeat(500)).length, 223)
})

test('filtering and disabling apply to every sink; file and HiLog receive only redacted text', () => {
  const r = runtime(), { DiagnosticLogger: log } = r.load('DiagnosticLogger')
  log.initializePersistentSink({ filesDir: '/sandbox' })
  log.debug('source','start','hidden')
  log.info('source','done','Authorization: Bearer secret')
  assert.equal(log.count(), 1)
  assert.equal(log.exportText().includes('secret'), false)
  assert.equal(JSON.stringify(r.emitted).includes('secret'), false)
  log.configure(false)
  log.error('app','failure','disabled')
  assert.equal(log.count(), 1)
  log.configure(true, 'error')
  log.warn('app','warn','hidden')
  log.error('app','failure','recorded')
  assert.equal(log.count(), 2)
})

test('credential failures never forward raw exception fields to the dialog, file or HiLog', () => {
  const r = runtime(), { DiagnosticLogger: log } = r.load('DiagnosticLogger')
  log.initializePersistentSink({ filesDir: '/sandbox' })
  const prefix = 'backup_credential_write_failed:source_web_sessions:'
  const unsafe = 'aliasFixture https://fixture.invalid Cookie: sid=fixture apiKey=fixture'
  for (const detail of ['code_17100005', 'backup_cookie_write_failed', unsafe]) {
    const error = Object.assign(new Error(prefix + detail), {code:unsafe, name:unsafe, stack:'  at '+unsafe})
    log.exception('backup_management_page', 'restore_failed', error)
    assert.equal(log.errorSummary(error),'reason=backup_credential_write_failed'+
      (detail===unsafe?'':' stage=source_web_sessions detail='+detail))
  }
  for (const output of [log.exportText(),JSON.stringify(r.emitted),...r.files.values()]) {
    assert.doesNotMatch(output,/fixture|https?:|alias|sid=|apiKey/i)
  }
  assert.match(JSON.stringify(r.emitted),/code_17100005/)
})

test('reused, copied and externally frozen events remain redacted through storage and export', () => {
  const r=runtime(), { DiagnosticsRedactor: redactor }=r.load('DiagnosticsRedactor')
  const { DiagnosticsStore: store }=r.load('DiagnosticsStore')
  const { DiagnosticsLogFileSink: sink }=r.load('DiagnosticsLogFileSink')
  const { DiagnosticsLogFormatter: formatter }=r.load('DiagnosticsLogFormatter')
  sink.initialize({filesDir:'/sandbox'})
  const raw={ts:1,level:'info',category:'source',event:'done',message:'token=fixtureSecretA'}
  const safe=redactor.sanitizeEvent(raw)
  store.append(safe)
  // A retained event must not gain secrets if its caller later changes either
  // the original input or the sanitized value it handed to the store.
  raw.message='Cookie: sid=fixtureSecretB'
  Reflect.set(safe,'message','status=changed token=fixtureSecretC')
  assert.equal(formatter.formatEntry(safe).includes('status=changed'),true)
  const forged={...safe,message:'password=fixtureSecretD'}
  const external=Object.freeze({...raw,message:'token=fixtureSecretE'})
  for(const entry of [safe,forged,external,raw]) {
    store.append(entry);sink.append(entry)
    assert.equal(formatter.formatEntry(entry).includes('fixtureSecret'),false)
  }
  const getter=redactor.sanitizeEvent({...raw,message:'safe'})
  let reads=0
  Object.defineProperty(getter,'message',{get:()=>++reads===1?'safe':'token=fixtureSecretF'})
  assert.equal(formatter.formatEntry(getter).includes('fixtureSecret'),false)
  store.append(getter);sink.append(getter)
  const output=store.exportText()+store.exportJsonlText()+[...r.files.values()].join('')
  assert.equal(output.includes('fixtureSecret'),false)
  assert.equal(store.count(),6)
  for(const line of store.exportJsonlText().split('\n')) {
    const entry=JSON.parse(line)
    assert.equal(entry.category,'source');assert.equal(entry.event,'done')
    assert.equal(typeof entry.message,'string')
  }
})

test('event reuse retains the original extra-pass handling of quoted credential tails', () => {
  const r=runtime(), { DiagnosticsRedactor: redactor }=r.load('DiagnosticsRedactor')
  const { DiagnosticsStore: store }=r.load('DiagnosticsStore')
  const { DiagnosticsLogFileSink: sink }=r.load('DiagnosticsLogFileSink')
  const { DiagnosticsLogFormatter: formatter }=r.load('DiagnosticsLogFormatter')
  sink.initialize({filesDir:'/sandbox'})
  for(const [message,expected] of [
    ['token="fixtureSecretA"fixtureSecretB','token=<redacted>'],
    ["password='fixtureSecretC'fixtureSecretD",'password=<redacted>'],
    ['token="a"b status=done','token=<redacted> status=done'],
  ]) {
    const once=redactor.sanitizeEvent({ts:1,level:'info',category:'source',event:'test',message})
    assert.equal(formatter.formatEntry(once).endsWith(' '+expected),true)
    store.append(once);sink.append(once)
    assert.equal(store.snapshot().at(-1).message,expected)
  }
  assert.equal([...r.files.values()].join('').includes('fixtureSecret'),false)
  assert.equal(store.exportText().includes('fixtureSecret'),false)
})

test('real export and ordinary save use log files while retaining legacy cache bounds', async () => {
  const text='diagnostics.manual_marker user_marked=true'
  const r=runtime({'./DiagnosticsSettings':{DiagnosticsSettings:{exportText:()=>text}}})
  const { DiagnosticsFileExport: exporter }=r.load('DiagnosticsFileExport')
  const context={filesDir:'/sandbox',cacheDir:'/sandbox/cache'}
  for(let i=1;i<=4;i++)r.files.set('/sandbox/cache/diagnostics_exports/koma-log-export-2000010'+i+'-000000.txt','old-export')
  const source=fs.readFileSync(path.join(root,'../pages/DiagnosticsSettingsContent.ets'),'utf8')
    .replace('export struct DiagnosticsSettingsContent','export class DiagnosticsSettingsContent')
  const tree=ts.createSourceFile('diagnostics-page',source,ts.ScriptTarget.Latest,true)
  const owner=tree.statements.find(n=>ts.isClassDeclaration(n)&&n.name?.text==='DiagnosticsSettingsContent')
  const methods=['toast','saveCurrent'].map(name=>owner.members.find(n=>ts.isMethodDeclaration(n)&&n.name.getText(tree)===name).getText(tree))
  const code=ts.transpileModule('class Content {'+methods.join('\n')+'} exports.Content=Content',{
    compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText
  for(const label of ['日志 (.log)','Log (.log)']) {
    const exports={},descriptions=[],events=[],toasts=[];let savedUri=''
    const picker={DocumentSaveOptions:class {},DocumentViewPicker:class {
      async save(options) {
        // SDK suffix resolution only; native selector rendering is verified on device.
        const parts=options.fileSuffixChoices[0].split('|');descriptions.push(parts[0])
        savedUri='file://docs/Download/'+options.newFileNames[0].replace(/\.[^.]+$/,'')+parts.at(-1)
        return [savedUri]
      }
    }}
    new Function('exports','picker','fileIo','AppStrings','DiagnosticsFileExport','DiagnosticLogger','komaToastOptions',code)(
      exports,picker,r.load('@kit.CoreFileKit').fileIo,{get:key=>key==='diagnostics_file_choice'?label:key},
      exporter,{info(_c,event){events.push(event)},warn(_c,event){if(event==='file_save_failed')events.push(event)}}, value=>value)
    const page=new exports.Content();page.busy=false;page.context=()=>context;page.refresh=()=>{}
    page.getUIContext=()=>({getPromptAction:()=>({showToast(options){toasts.push(options.message);throw Error('toast unavailable')}})})
    await page.saveCurrent()
    assert.match(savedUri,/\.log$/);assert.equal(r.files.get(savedUri),text)
    assert.deepEqual(descriptions,[label]);assert.equal(page.busy,false)
    assert.deepEqual(events,['file_saved']);assert.deepEqual(toasts,['diagnostics_saved'])
  }
  const cached=[...r.files.keys()].filter(name=>name.startsWith('/sandbox/cache/diagnostics_exports/'))
  assert.equal(cached.length,3)
  assert.ok(cached.some(name=>name.endsWith('.txt')))
  assert.ok(cached.some(name=>name.endsWith('.log')))
})

test('a diagnostics export is not returned when its file cannot be closed', () => {
  const r=runtime({'./DiagnosticsSettings':{DiagnosticsSettings:{exportText:()=> 'diagnostic'}}})
  let closes=0;r.io.closeSync=()=>{closes++;throw Error('close failed')}
  const { DiagnosticsFileExport: exporter }=r.load('DiagnosticsFileExport')
  assert.throws(()=>exporter.create({filesDir:'/sandbox',cacheDir:'/sandbox/cache'}),/Diagnostics file export failed/)
  assert.equal(closes,1)
  r.failWrites()
  assert.throws(()=>exporter.writeTextFile('/sandbox/file','text'),/disk full/)
  assert.equal(closes,2)
})

test('memory ring, rotation, total retention and previous-launch recovery stay bounded', () => {
  const r = runtime(), { DiagnosticLogger: log } = r.load('DiagnosticLogger')
  const { DiagnosticsLogFileSink: sink } = r.load('DiagnosticsLogFileSink')
  const date=new Date(Date.now()-3600000), pad=value=>String(value).padStart(2,'0')
  const stamp=date.getFullYear()+pad(date.getMonth()+1)+pad(date.getDate())+'-'+pad(date.getHours())+pad(date.getMinutes())+pad(date.getSeconds())
  const legacy='koma-log-'+stamp+'.txt'
  r.files.set('/sandbox/diagnostics_logs/'+legacy,'previous-launch-log')
  log.initializePersistentSink({ filesDir: '/sandbox' })
  assert.equal(sink.currentInfo().fileName.endsWith('.log'),true)
  assert.equal(sink.readLogFileText(legacy),'previous-launch-log')
  assert.ok(sink.listRetainedLogFiles().some(file=>file.fileName===legacy))
  for (let i=0; i<12000; i++) log.info('app','status', '中'.repeat(200))
  assert.equal(log.count(), 500)
  assert.ok(sink.listRetainedLogFiles().length > 1)
  assert.ok([...r.files.values()].every(value => Buffer.byteLength(value) <= 512 * 1024))
  assert.ok([...r.files.values()].reduce((sum, value) => sum + Buffer.byteLength(value), 0) <= 2 * 1024 * 1024)
  const old = sink.listRetainedLogFiles()[0].fileName
  log.closePersistentSink()
  log.initializePersistentSink({ filesDir: '/sandbox' })
  assert.ok(sink.readLogFileText(old).includes('app.status'))
  assert.equal(sink.isDiagnosticsLogFileName('../koma-log-20261022-120000.txt'), false)
  assert.equal(sink.readLogFileText('../preferences.xml'), '')
})

test('disk failure leaves memory diagnostics usable, and clearing memory retains files', () => {
  const r = runtime(), { DiagnosticLogger: log } = r.load('DiagnosticLogger')
  log.initializePersistentSink({ filesDir: '/sandbox' })
  log.info('app','started','ok')
  const before = [...r.files.values()].join('')
  log.clear()
  assert.equal(log.count(), 0)
  assert.equal([...r.files.values()].join(''), before)
  r.failWrites()
  log.warn('app','disk_test','memory_survives')
  assert.ok(log.exportBufferedText().includes('memory_survives'))
  assert.ok(log.exportText().includes('memory_survives'))
})


test('errors preserve platform code, known cause and code frames without arbitrary messages or identities', () => {
  const { DiagnosticsRedactor: redactor } = runtime().load('DiagnosticsRedactor')
  const error = Object.assign(new Error('secretTitle token=secretToken'), { code: 2300028 })
  error.stack = 'Error: secretTitle\n    at fetch (/data/storage/el2/secretTitle:1:2)\n    at load (ReaderPage.ets:42:5)'
  const summary = redactor.errorSummary(error)
  assert.match(summary, /code=2300028 reason=unclassified/)
  assert.match(summary, /ReaderPage.ets:42:5/)
  assert.equal(summary.includes('secret'), false)
  assert.match(redactor.errorSummary(new Error('reader_remote_image_http_403')), /reason=reader_remote_image_http_403/)
  assert.match(redactor.errorSummary(new Error('koma_reader_source_chapter_unsupported')), /reason=koma_reader_source_chapter_unsupported/)
  assert.match(redactor.errorSummary(new Error('sync_partial:sync_pack_not_found')), /reason=sync_partial:sync_pack_not_found/)
  const message = redactor.sanitizeString('comic=privateComic chapter=privateChapter uri=privateUri count=3')
  assert.equal(message.includes('private'), false)
  assert.match(message, /count=3/)
})

test('interleaved operations keep unique identities, context, duration and exactly one terminal event', () => {
  const r = runtime(), { DiagnosticLogger: log } = r.load('DiagnosticLogger')
  log.initializePersistentSink({ filesDir: '/sandbox' })
  const first = log.begin('source', 'request', 'source=com.first')
  const second = log.begin('source', 'request', 'source=com.second')
  second.finish('completed', 'count=4')
  first.fail(Object.assign(new Error('privateMessage'), { code: 2300028 }))
  first.finish('completed', 'should_not_appear')
  const lines = log.exportBufferedText().split('\n').filter(line => line.includes('source.request.'))
  assert.equal(lines.length, 4)
  const ids = lines.map(line => line.match(/op=([^ ]+)/)[1])
  assert.notEqual(ids[0], ids[1])
  assert.equal(ids[0], ids[3])
  assert.equal(ids[1], ids[2])
  assert.match(lines[3], /source=com.first.*status=failed durationMs=\d+.*code=2300028/)
  assert.equal(lines.join('').includes('privateMessage'), false)
  assert.equal(log.exportText().includes('should_not_appear'), false)
  log.configure(true, 'warn')
  log.begin('download', 'chapter', 'pages=2').finish('partial', 'reason=page_fetch_failed')
  assert.match(log.exportBufferedText(), /pages=2.*status=partial.*reason=page_fetch_failed/)
})


test('ordinary source operation logging preserves responses and thrown objects without request content', async () => {
  const r = runtime(), { DiagnosticLogger: log } = r.load('DiagnosticLogger')
  const { diagnoseSourceOperation: run } = r.load('../sourceRuntime/SourceRuntimeRunner')
  log.initializePersistentSink({ filesDir: '/sandbox' })
  const request = JSON.stringify({ sourceId: 'com.fixture', operation: 'get_manga',
    args: { mangaId: 'secretWork', query: 'secretQuery' }, settings: { token: 'secretToken' } })
  const response = '{"ok":true,"data":{"items":[{"title":"secretTitle"}]}}'
  assert.equal(await run(request, async () => response), response)
  // bdbb0b03b keeps source error summaries. Exercise secrets in the message and the raw response separately.
  const failed = JSON.stringify({ ok: false, error: { code: 'network_error',
    message: 'quota https://example.com/secretUrl Cookie: sid=secretCookie',
    body: 'secretBody' } })
  assert.equal(await run(request, async () => failed), failed)
  const body = JSON.stringify({ ok: false, error: { code: 'network_error', message: 'responseBody=secretBody' } })
  assert.equal(await run(request, async () => body), body)
  assert.equal(await run(request, async () => 'invalid response'), 'invalid response')
  const original = Object.assign(new Error('secretThrown'), { code: 2300028 })
  await assert.rejects(run(request, async () => { throw original }), error => error === original)
  const text = log.exportText()
  assert.equal(text.includes('secret'), false)
  assert.match(text, /source=com.fixture operation=get_manga.*status=completed/)
  assert.match(text, /reason=network_error/)
  assert.match(text, /sourceError=quota <url> <redacted-header>/)
  assert.match(text, /reason=source_response_invalid_json/)
  assert.match(text, /code=2300028/)
})


function readerImageRequestRuntime({ headers, error, responseCode = 200, observerFails = false, coverImage = false, chapterImage = false, transfer }) {
  const r = runtime(), { DiagnosticLogger: log } = r.load('DiagnosticLogger')
  const file = path.join(__dirname, '../entry/src/main/ets/model/ReaderPageSourceAdapter.ets')
  const source = ts.createSourceFile(file, fs.readFileSync(file, 'utf8'), ts.ScriptTarget.Latest, true)
  const functions = source.statements.filter(node => ts.isFunctionDeclaration(node) &&
    ['waitForCancellableImageRead', 'downloadReaderRemoteBytes', 'readerImageDiagnosticTarget', 'readerImageHeaderNames',
      'readerImageTicketBytes', 'readerImageResponseLength'].includes(node.name?.text))
  const constants = source.statements.filter(node => ts.isVariableStatement(node) &&
    ['READER_IMAGE_READ_TIMEOUT_MS', 'READER_IMAGE_CONNECT_TIMEOUT_MS', 'LARGE_READER_IMAGE_READ_TIMEOUT_MS', 'COVER_IMAGE_READ_TIMEOUT_MS',
      'COVER_IMAGE_CONNECT_TIMEOUT_MS', 'NETWORKKIT_DEFAULT_BUFFER_BYTES', 'READER_PAGE_IMAGE_BUFFER_BYTES']
      .some(name => node.declarationList.declarations.some(declaration => declaration.name.getText(source) === name)))
  let observer, destroyed = false, options
  const bytes = new ArrayBuffer(7)
  const http = {
    RequestMethod: { GET: 'GET' }, HttpDataType: { ARRAY_BUFFER: 'buffer' },
    createHttp: () => ({
      on(event, callback) {
        assert.equal(event, 'headersReceive')
        if (observerFails) throw Error('privateObserverFailure')
        observer = callback
      },
      async request(_url, requestOptions) {
        options = requestOptions
        if (headers !== undefined) observer?.(headers)
        if (error) throw error
        if (transfer) return transfer()
        return { responseCode, result: bytes }
      },
      destroy() { destroyed = true },
    }),
  }
  const exports = {}
  const js = ts.transpileModule(constants.map(node => node.getText(source)).join('\n') + '\n' +
    functions.map(node => node.getText(source)).join('\n') + '\nexports.fetch = downloadReaderRemoteBytes', {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  }).outputText
  vm.runInNewContext(js, { exports, http, DiagnosticLogger: log, httpHeadersForReaderRequest: value => value,
    waitForSourceRequestSlot: async () => {}, appSourceRuntimeRegistry: { lookup: () => ({}) }, setTimeout, clearTimeout,
    SourceRuntimeError: class SourceRuntimeError extends Error {} })
  return { run: cancellation => exports.fetch('https://example.test/privateWork', { Authorization: 'privateToken' },
    '', undefined, chapterImage, undefined, coverImage, undefined, true, undefined, undefined,
    undefined, cancellation),
    bytes, log, destroyed: () => destroyed, options: () => options }
}

test('cancelling an active chapter image releases its native request before the server responds', async () => {
  const { ReaderCancellation } = require('./reader_cancellation_fixture.cjs')(ts)
  const cancellation = new ReaderCancellation()
  let startTransfer, respond, timeout
  const started = new Promise(resolve => { startTransfer = resolve })
  const native = new Promise(resolve => { respond = resolve })
  const reader = readerImageRequestRuntime({ chapterImage: true, transfer: () => { startTransfer(); return native } })
  const request = reader.run(cancellation)
  await started
  cancellation.cancel()
  try {
    await assert.rejects(Promise.race([request, new Promise((_, reject) => {
      timeout = setTimeout(() => reject(new Error('native request still blocking cancellation')), 300)
    })]), /reader_request_cancelled/)
    assert.equal(reader.destroyed(), true)
  } finally {
    clearTimeout(timeout)
    respond({ responseCode: 200, result: reader.bytes })
    await Promise.allSettled([request])
  }
})

test('reader HTTP failures retain observed response metadata without inventing received bytes', async () => {
  for (const headers of [undefined, { 'Content-Length': '28793918', 'Set-Cookie': 'privateCookie' }, { 'content-length': 'invalid' }]) {
    const r = readerImageRequestRuntime({ headers, error: Object.assign(new Error('privateBody'), { code: 2300028 }) })
    await assert.rejects(r.run(), /reader_remote_image_fetch_failed_2300028/)
    const text = r.log.exportBufferedText()
    assert.match(text, new RegExp('responseStarted=' + (headers !== undefined)))
    assert.match(text, new RegExp('declaredBytes=' + (headers?.['Content-Length'] || '-1')))
    assert.match(text, /receivedBytes=unknown.*code=2300028/)
    assert.equal(text.includes('private'), false)
    assert.equal(r.destroyed(), true)
    assert.equal(r.options().readTimeout, 60000)
    // #340 shortened connection establishment from 30s to 10s, independently of transfer time.
    assert.equal(r.options().connectTimeout, 10000)
    assert.equal(r.options().maxLimit, undefined)
  }
})

test('reader HTTP diagnostics preserve returned bytes and survive unavailable or malformed observers', async () => {
  for (const config of [{ headers: { 'cOnTeNt-LeNgTh': '7' } }, { observerFails: true }, { headers: null }]) {
    const r = readerImageRequestRuntime(config)
    assert.equal(await r.run(), r.bytes)
    assert.equal(r.destroyed(), true)
    const text = r.log.exportBufferedText()
    assert.match(text, /status=completed.*bytes=7/)
    assert.equal(text.includes('private'), false)
  }
})

test('cover, ordinary and chapter image requests use separate transfer budgets after connecting', async () => {
  for (const [options, readTimeout, maxLimit] of [
    [{ coverImage: true }, 15000, undefined],
    [{}, 60000, undefined],
    [{ chapterImage: true }, 90000, 64 * 1024 * 1024],
  ]) {
    const image = readerImageRequestRuntime({ headers: { 'Content-Length': '7' }, ...options })
    assert.equal(await image.run(), image.bytes)
    assert.equal(image.options().connectTimeout, 10000)
    assert.equal(image.options().readTimeout, readTimeout)
    assert.equal(image.options().maxLimit, maxLimit)
  }
})
