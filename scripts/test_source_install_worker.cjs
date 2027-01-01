const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH || '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.join(__dirname, '../entry/src/main/ets')
const settingsV2 = evaluate('sourceRuntime/SourceSettingsV2.ets', () => ({}))
function functions(file, names, globals) {
  const source = (file.endsWith('SourcePackageImporter.ets') ? fs.readFileSync(path.join(root,'sourceRuntime/SourcePackageMetadata.ets'),'utf8')+'\n' : '') + fs.readFileSync(path.join(root, file), 'utf8')
  const tree = ts.createSourceFile(file, source, ts.ScriptTarget.Latest, true)
  const declarations = names.map(name => {
    const node = tree.statements.find(n => ts.isFunctionDeclaration(n) && n.name?.text === name)
    assert.ok(node, name)
    return node.getText(tree).replace(/^export /, '')
  }).join('\n')
  const code = ts.transpileModule(declarations + `\nObject.assign(exports,{${names.join(',')}})`, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const exports = {}
  globals = { ...settingsV2, ...globals }
  const bindings = file.endsWith('SourcePackageImporter.ets') ?
    { ...evaluate('utils/ZipRecordLayout.ets', () => ({})), ...globals } : globals
  new Function('exports', ...Object.keys(bindings), code)(exports, ...Object.values(bindings))
  return exports
}
function evaluate(file, requireModule, globals = {}) {
  const code = ts.transpileModule(fs.readFileSync(path.join(root, file), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const exports = {}
  new Function('exports', 'require', ...Object.keys(globals), code)(exports, name => name === './SourceSettingsV2' ? settingsV2 : requireModule(name), ...Object.values(globals))
  return exports
}
const registryFile = 'sourceRuntime/SourceRuntimeAppRegistry.ets'
const response = { ok: true, operation: 'source_info', data: { capabilities: { search: true, pages: true } } }
function deferred() { let resolve, reject; const promise = new Promise((a,b) => { resolve=a; reject=b }); return {promise,resolve,reject} }
test('source package readers finish partial reads and reject a premature end', t => {
  const os = require('node:os')
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-source-short-read-'))
  const filePath = path.join(directory, 'source.wasm')
  const bytes = Buffer.from([1, 2, 3, 4, 5, 6])
  fs.writeFileSync(filePath, bytes)
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }))
  for (const source of ['sourceRuntime/SourcePackageBackupExport.ets', 'sourceRuntime/SourceRuntimeRegistry.ets', 'sourceRuntime/SourcePackageImporter.ets']) {
    let calls = 0
    let closed = 0
    let truncate = false
    let statSource
    const io = {
      OpenMode: { READ_ONLY: 0 },
      openSync: file => ({ fd: fs.openSync(file, 'r') }),
      closeSync: file => { closed++; fs.closeSync(file.fd) },
      statSync: source => { statSource = source; return typeof source === 'number' ? fs.fstatSync(source) : fs.statSync(source) },
      readSync: (fd, target) => {
        calls++
        if (truncate && calls > 1) return 0
        return fs.readSync(fd, Buffer.from(target), 0, Math.min(2, target.byteLength), null)
      },
    }
    const { readBytesSync } = functions(source, ['readBytesSync'], {
      fs: io, closeFileQuietly: file => { if (file) io.closeSync(file) },
    })
    assert.deepEqual(Buffer.from(readBytesSync(filePath)), bytes, source)
    assert.equal(calls, 3, source)
    assert.equal(typeof statSource, 'number', source)
    calls = 0
    truncate = true
    assert.throws(() => readBytesSync(filePath), /source_file_read_incomplete/, source)
    assert.equal(closed, 2, source)
  }
})
test('smoke package file reader finishes partial reads and rejects incomplete input', t => {
  const os = require('node:os')
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-smoke-short-read-'))
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }))
  const bytes = Buffer.from([1, 2, 3, 4, 5, 6])
  fs.writeFileSync(path.join(directory, 'source.zip'), bytes)
  let reads = 0
  let closed = 0
  let truncate = false
  let statSource
  const io = {
    OpenMode: { READ_ONLY: 0 },
    openSync: file => ({ fd: fs.openSync(file, 'r') }),
    statSync: source => { statSource = source; return typeof source === 'number' ? fs.fstatSync(source) : fs.statSync(source) },
    readSync: (fd, target) => {
      reads++
      if (truncate && reads > 1) return 0
      return fs.readSync(fd, Buffer.from(target), 0, Math.min(2, target.byteLength), null)
    },
    closeSync: file => { closed++; fs.closeSync(file.fd) },
  }
  const { readSmokeFileBytes } = functions('sourceRuntime/SourceRuntimeDeviceSmoke.ets',
    ['smokeFileName', 'readSmokeFileBytes'], { fs: io, joinSourceRuntimeSmokePath: path.join })
  assert.deepEqual(Buffer.from(readSmokeFileBytes(directory, 'source.zip')), bytes)
  assert.equal(typeof statSource, 'number')
  reads = 0
  truncate = true
  assert.equal(readSmokeFileBytes(directory, 'source.zip'), undefined)
  assert.equal(closed, 2)
})
test('smoke result write reports a close failure instead of aborting result reporting', () => {
  let closed = 0
  let failClose = true
  const { writeSourceRuntimeSmokeResultFile } = functions('sourceRuntime/SourceRuntimeDeviceSmoke.ets',
    ['writeSourceRuntimeSmokeResultFile'], {
      fs: { OpenMode: { WRITE_ONLY: 1, CREATE: 2, TRUNC: 4 }, openSync: () => ({ fd: 1 }),
        writeSync() {}, closeSync() { closed++; if (failClose) throw Error('close failure') } },
      joinSourceRuntimeSmokePath: (dir, name) => `${dir}/${name}`,
      SOURCE_RUNTIME_SMOKE_RESULT_FILE_NAME: 'result.json',
    })
  const result = {}
  assert.equal(writeSourceRuntimeSmokeResultFile('/files', result), false)
  assert.equal(result.sourceRuntimeSmokeResultFileWriteOk, false)
  assert.equal(closed, 1)
  failClose = false
  assert.equal(writeSourceRuntimeSmokeResultFile('/files', result), true)
  assert.equal(result.sourceRuntimeSmokeResultFileWriteOk, true)
  assert.equal(closed, 2)
})
test('a late invalid backup source discards earlier staged packages before the registry can change', async () => {
  const written = new Map()
  const directories = new Set()
  const staged = functions(registryFile, ['prepareSourcePackagesFromBackup', 'removeStagedSourcePackageBackups'], {
    appSourceRoot: () => '/files', appSourcePackagesRoot: () => '/files/packages',
    joinSourceRuntimePath: (parent, child) => `${parent}/${child}`, ensureDirSync: dir => directories.add(dir),
    SOURCE_PACKAGE_MANIFEST_FILE: 'manifest.json',
    writeTextSync: (filename, content) => written.set(filename, content),
    writeBytesSync: (filename, content) => written.set(filename, content),
    removeAppSourcePackageDir: async (_context, dir) => {
      for (const path of written.keys()) if (path.startsWith(dir + '/')) written.delete(path)
      for (const path of directories) if (path === dir || path.startsWith(dir + '/')) directories.delete(path)
    },
    validateSourcePackageBackupPayload: entry => entry.valid ? { value: {
      manifest: { runtime: { wasmPath: 'source.wasm', wasmSha256: 'fixture-hash' } }, wasmBytes: new Uint8Array([1, 2]),
    } } : { reasonCode: 'source_package_byte_count_mismatch' },
  })
  const result = await staged.prepareSourcePackagesFromBackup({}, [], {
    count: 2,
    async read(index) {
      if (index === 1) assert.equal(written.size, 3, 'the previous source has already reached disk')
      return { sourceId: `fixture-${index}`, version: '1', enabled: true, valid: index === 0 }
    },
  })
  assert.deepEqual(result, { ok: false, reasonCode: 'source_package_byte_count_mismatch' })
  assert.equal(written.size, 0)
  assert.deepEqual(Array.from(directories), ['/files', '/files/packages'])
})
test('restoring an unchanged source reuses verified WASM and a later missing file restores previous entries', async () => {
  const original = { sourceId: 'same', wasmBytes: Uint8Array.from([1, 2]) }
  const entries = new Map([[original.sourceId, original]])
  const discarded = []
  const { commitStagedSourcePackages } = functions(registryFile,
    ['commitStagedSourcePackages', 'removeStagedSourcePackageBackups'], {
      appSourceRuntimeRegistry: {
        lookup: id => ({ entry: entries.get(id) }),
        remove(id) { const entry = entries.get(id); entries.delete(id); return entry },
        register(entry) { entries.set(entry.sourceId, entry); return { ok: true } },
      },
      sha256Hex: bytes => Buffer.from(bytes).toString('hex'),
      readBytesSync: file => { assert.equal(file, '/stage/new/source.wasm'); throw Error('staged file lost') },
      restoreRuntimeRegistryEntry: entry => entries.set(entry.sourceId, entry),
      removeAppSourcePackageDir: async (_context, dir) => discarded.push(dir),
      persistInstalledSources() {}, SourceRuntimeStateBridge: { notifyChanged() {} }, IMPORTED_SOURCE_ROUTE: 'imported',
    })
  const staged = (sourceId, wasmHash, packageDir = `/stage/${sourceId}`) => ({ sourceId, wasmHash, packageDir,
    wasmPath: `${packageDir}/source.wasm`, manifest: { runtime: { wasmSizeBytes: 2 } } })
  assert.equal((await commitStagedSourcePackages({}, [staged('same', '0102', '/stage/first-restore')], true)).ok, true)
  const replacement = entries.get('same')
  assert.equal(replacement.wasmBytes, original.wasmBytes)
  const failed = await commitStagedSourcePackages({}, [staged('same', '0102'), staged('new', '0304')], true)
  assert.equal(failed.reasonCode, 'source_package_staging_unreadable')
  assert.deepEqual(Array.from(entries.values()), [replacement])
  assert.deepEqual(discarded, ['/stage/same', '/stage/new'])
})
test('Browse source publication keeps unchanged row inputs while retaining metadata, order and removal updates',()=>{
  const source=fs.readFileSync(path.join(root,'viewmodel/BrowseViewModel.ets'),'utf8')
  const tree=ts.createSourceFile('browse.ts',source,ts.ScriptTarget.Latest,true)
  const owner=tree.statements.find(n=>ts.isClassDeclaration(n)&&n.name?.text==='BrowseViewModel')
  const method=owner.members.find(n=>n.name?.text==='loadInstalledSources').getText(tree)
  const code=ts.transpileModule(`export class Model { ${method} }`,{
    compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020},
  }).outputText
  const exports={};new Function('exports','safeSourceBrowseErrorText',code)(exports,()=> 'failed')
  let rows=[{sourceId:'a',displayName:'A',version:'1',localizedNames:{zh:'甲'},capabilities:['search']},
    {sourceId:'b',displayName:'B',version:'1',icon:'file:///b.png'}],failed=false
  const model=new exports.Model();Object.assign(model,{sources:[],registry:{listInstalledSourceSummaries:()=>{
    if(failed)throw Error('failed');return structuredClone(rows)
  }}})
  model.loadInstalledSources();const [a,b]=model.sources,first=model.sources
  rows[0].version='2';model.loadInstalledSources()
  assert.notEqual(model.sources,first);assert.notEqual(model.sources[0],a);assert.equal(model.sources[1],b)
  assert.deepEqual(model.sources,rows)
  const updated=model.sources[0];rows[0].localizedNames.zh='乙';model.loadInstalledSources()
  assert.notEqual(model.sources[0],updated);assert.equal(model.sources[1],b)
  rows=[rows[1]];model.loadInstalledSources();assert.deepEqual(model.sources,[b]);assert.equal(model.sources[0],b)
  failed=true;model.loadInstalledSources();assert.deepEqual(model.sources,[])
  assert.equal(model.sourceErrorMessage,'failed');assert.equal(model.loadingSources,false)
})
function installFixture(appVersionSupported = true, minAppVersion = '0', installed = {}, manifest = {}, archivedBytes) {
  const probe = deferred(), events = [], old = {sourceId:'one',enabled:false,archivePath:'/packages/old/source.koma', ...installed}, other = {sourceId:'other'}
  let entries=[other,old], persistFails=false, registerFails=false, notifyFails=false, next
  const archives = new Map()
  if (archivedBytes) archives.set(old.archivePath, archivedBytes)
  const fileIo = {
    accessSync: () => true, OpenMode: { READ_ONLY: 0 },
    async stat(path) { return { size: archives.get(path).byteLength } },
    async open(path) { return { fd: { path, offset: 0 } } },
    async read(fd, buffer) {
      const remaining = archives.get(fd.path).subarray(fd.offset, fd.offset + buffer.byteLength)
      new Uint8Array(buffer).set(remaining)
      fd.offset += remaining.byteLength
      return remaining.byteLength
    },
    async close() {},
  }
  const registry={ list:()=>entries.slice(), lookup:id=>({entry:entries.find(e=>e.sourceId===id)}),
    remove:id=>{const e=entries.find(e=>e.sourceId===id);events.push('remove:'+id);entries=entries.filter(e=>e.sourceId!==id);return e},
    register:(entry,index)=>{events.push('register');next=entry;if(registerFails)return {ok:false,reasonCode:'register_failed'};entries.splice(index,0,entry);return {ok:true}} }
  const globals={appSourceRuntimeRegistry:registry, ensureDirSync:()=>{},appSourceRoot:()=>'/files',appSourcePackagesRoot:()=>'/packages',joinSourceRuntimePath:(a,b)=>a+'/'+b,writeBytesSync:()=>{},
    importLocalSourceArchive: async (bytes, archivePath) => {
      if (bytes) archives.set(archivePath, bytes)
      return { ok:true, manifest:{package:{id:'one',name:'One',minAppVersion},permissions:{webSessionOrigins:[]},...manifest},
        wasmBytes:new Uint8Array([1,2]), hashOk:true }
    },
    removeAppSourcePackageDir:async(_c,p)=>{events.push('delete:'+p)},isSourcePackageCompatible: typeof appVersionSupported === 'function' ? appVersionSupported : () => appVersionSupported,
    runSourceOperationFromValidatedBytesAsync:async(request,bytes)=>{const r=JSON.parse(request);assert.equal(r.operation,'source_info');assert.deepEqual(r.settings,{});assert.equal(r.hostHints.network,false);assert.equal(registry.lookup('one').entry,old);events.push('probe');return probe.promise},
    IMPORTED_SOURCE_ROUTE:'imported', DiagnosticLogger:{error(){},info(){},warn(){},exception(){}},persistInstalledSources:()=>{events.push('persist');if(persistFails)throw Error('disk')},
    restoreRuntimeRegistryEntry:(entry,index)=>{events.push('restore');if(entry&&!entries.some(e=>e.sourceId===entry.sourceId))entries.splice(index,0,entry)},
    appSourceSettingsStore:{sourcePackageChanged(){}},
    fs:fileIo,readInstalledSourcePackageManifest:()=>manifest,
    SourceRuntimeStateBridge:{notifyChanged:()=>{ events.push('notify'); if (notifyFails) throw Error('refresh'); }},newSourceImportDirectory:()=>'/packages/new',Date,
    buffer:{from:bytes=>Buffer.from(bytes)},
    util:{generateRandomUUID:()=> 'fresh-storage'},
    ...evaluate('Sha256.ets', () => ({cryptoFramework:{createMd:()=>{
      const hash=require('node:crypto').createHash('sha256')
      return {update:async({data})=>hash.update(data),digest:async()=>({data:hash.digest()})}
    }}})),
    sourceSessionStorageIdentity:e=>e.sessionStorageIdentity ?? e.archivePath,
    sourceWebPackageIdentity:e=>e.archivePath,
    SourcePrivateSessionHost:{retirePackageCalls:id=>events.push('retire:'+id)} }
  const api=functions(registryFile,['sourceInfoCapabilityToken','detectSourceRuntimeCapabilities','sourceLoginScope',
    'sourceArchiveDigest','sourceArchiveMatches','installedSourceManifestMatches','registerSourcePackageArchive','installFromBytes'],
    {...globals,BackupRestoreActivity:{runWrite:async work=>work()}})
  return {api,probe,events,old,registry,set persistFails(v){persistFails=v},set registerFails(v){registerFails=v},set notifyFails(v){notifyFails=v},get next(){return next}}
}
test('a missing settings export disables only settings and an unknown required feature keeps the installation', async () => {
  const compatible = functions(registryFile, ['isSourcePackageCompatible'], { installFeatures: new Set(['source_settings_v2']) })
  const manifest = { package: { id:'one', name:'One', optionalHostFeatures:['source_settings_v2'] },
    operationCapabilities: ['pages', 'settings'] }
  const f = installFixture(compatible.isSourcePackageCompatible, '0', {}, manifest)
  const run = f.api.registerSourcePackageArchive({}, new Uint8Array([1]), 'source.koma', 'one', '/packages/new')
  f.probe.resolve({ ok: true, operation: 'source_info', data: { capabilities: { settings:true, pages:true } } })
  assert.equal((await run).ok, true)
  assert.deepEqual(f.next.capabilities, ['sourceInfo', 'pages'])
  const refused = installFixture(compatible.isSourcePackageCompatible, '0', {}, {
    package: { id:'one', name:'One', requiredHostFeatures:['future_required_v9'] },
  })
  const result = await refused.api.registerSourcePackageArchive({}, new Uint8Array([1]), 'source.koma', 'one', '/packages/new')
  assert.equal(result.reasonCode, 'app_version_unsupported')
  assert.equal(refused.registry.lookup('one').entry, refused.old)
  assert.equal(refused.events.includes('probe'), false)
})

test('a registry notification error keeps the saved source and its archive', async () => {
  const f=installFixture()
  f.notifyFails=true
  const installing=f.api.registerSourcePackageArchive({},new Uint8Array([1]),'source.koma','one','/packages/new')
  f.probe.resolve(response)
  const result=await installing
  assert.equal(result.ok,true)
  assert.equal(result.refreshFailed,true)
  assert.equal(f.registry.lookup('one').entry,f.next)
  assert.equal(f.next.enabled,false)
  assert.equal(f.events.includes('delete:/packages/new'),false)
})
test('identical local archives retain the installed entry and incompatible updates cannot inherit its session', async () => {
  const catalog = 'https://catalog.example/index.json'
  const auth = {kind:'credentials',loginUrl:'https://account.example/login',credentialStorage:'memory'}
  const installed = {catalogOrigin:catalog, manifestVersion:'1.0.0', hashOk:true, authentication:auth,
    sessionStorageIdentity:'original-storage', manifestPath:'/packages/old/package/manifest.json',
    wasmPath:'/packages/old/package/source.wasm', wasmBytes:new Uint8Array([1,2])}
  const archive = new Uint8Array([1])
  const local = installFixture(true, '0', installed, {
    package:{id:'one',name:'One',version:'1.0.0'}, permissions:{authentication:auth},
  }, archive)
  assert.equal((await local.api.registerSourcePackageArchive({}, archive, 'renamed.zip', undefined, '/packages/new')).ok, true)
  assert.equal(local.registry.lookup('one').entry, local.old)
  assert.deepEqual(local.events, ['delete:/packages/new'])

  const damaged = installFixture(true, '0', {...installed, packageManifestUnavailable:true}, {
    package:{id:'one',name:'One',version:'1.0.0'}, permissions:{authentication:auth},
  }, archive)
  const repair = damaged.api.registerSourcePackageArchive({}, archive, 'renamed.zip', undefined, '/packages/new')
  damaged.probe.resolve(JSON.stringify(response))
  assert.equal((await repair).ok, true)
  assert.equal(damaged.next.catalogOrigin, catalog)
  assert.equal(damaged.next.sessionStorageIdentity, 'original-storage')
  assert.equal(damaged.next.enabled, false)
  assert(damaged.events.indexOf('persist') < damaged.events.indexOf('delete:/packages/old'))

  for (const [preserveSession, authentication, expected] of [
    [true, {...auth, usernameLabel:'Email'}, 'original-storage'],
    [true, {...auth, loginUrl:'https://other.example/login'}, undefined],
    [false, auth, undefined],
  ]) {
    const f = installFixture(true, '0', installed, {
      package:{id:'one',name:'One',version:'1.1.0'}, permissions:{authentication},
    })
    const running = f.api.registerSourcePackageArchive({}, archive, 'new.koma', 'one', '/packages/new', catalog,
      () => true, preserveSession)
    f.probe.resolve(JSON.stringify(response))
    assert.equal((await running).ok, true)
    assert.equal(f.next.sessionStorageIdentity, expected ?? 'source-session:fresh-storage')
    assert.equal(f.events.includes('retire:one'), expected !== undefined)
  }
})
test('an incompatible archive reports its required app version before probing or replacing the installed source', async () => {
  const fixture = installFixture(false, '1.2.0')
  const result = await fixture.api.registerSourcePackageArchive({}, new Uint8Array([1]), 'source.koma', 'one', '/packages/new')
  assert.deepEqual(result, { ok: false, reasonCode: 'app_version_unsupported', requiredAppVersion: '1.2.0' })
  assert.equal(fixture.registry.lookup('one').entry, fixture.old)
  assert.deepEqual(fixture.events, ['delete:/packages/new'])
})
test('validated bytes use the existing worker executor, copied bytes and no HTTP identity',async()=>{
  const pending=deferred(), original=new Uint8Array([7,8]);let call, executed=0
  const executor=()=>{executed++}
  // The production worker path now decorates requests with host features; use
  // its real helper rather than leaving that dependency undefined in the fixture.
  const hostFeatures=functions('sourceRuntime/SourceHostFeatures.ets',['sourceHostFeatures','sourceRequestWithHostFeatures'],{})
  const executionIdentity = evaluate('sourceRuntime/SourceRuntimeExecutionIdentity.ets', name => {
    throw Error('unexpected worker identity dependency ' + name)
  })
  const worker = evaluate('sourceRuntime/SourceRuntimeWorkerClient.ets', name => {
    if (name === './SourceBodyHost') return { SourceBodyHost: { available: () => false } }
    if (name === './SourceRuntimeEnvironment') return { sourceRequestWithEnvironment: value => value }
    if (name === '@kit.ArkTS') return { taskpool: { execute: (...args) => { call=args;return pending.promise } } }
    if (name === './SourceRuntimeExecutionIdentity') return executionIdentity
    if (name === './SourceRuntimeWorker') return { executeSourceRuntimeRequest: executor }
    if (name === './SourcePrivateSessionHost') return { SourcePrivateSessionHost: {
      callAdmission: () => () => true,
      beginCall: httpContextJson => ({ id: '', httpContextJson }),
      webTokenResultIsCurrent: callId => callId === '',
    } }
    throw Error('unexpected worker dependency ' + name)
  })
  const api=functions('sourceRuntime/SourceRuntimeService.ets',['runSourceOperationFromValidatedBytesAsync'],
    {...hostFeatures,executeRegisteredSourceRequest:worker.executeSourceRequestInWorker})
  const running=api.runSourceOperationFromValidatedBytesAsync('request',original)
  await Promise.resolve()
  assert.equal(call[0],executor);assert.notEqual(call[2],original);assert.deepEqual(Array.from(call[2]),[7,8]);assert.equal(call[3],'');assert.equal(executed,0)
  original[0]=9;assert.equal(call[2][0],7);pending.resolve(JSON.stringify(response));assert.deepEqual(await running,response)
})
test('archive digest worker keeps importer bytes and the synchronous validation boundaries',async()=>{
  const { createHash } = require('node:crypto')
  const digest = functions('sourceRuntime/SourcePackageHashWorker.ets',['computeSourcePackageSha256'],{
    ...evaluate('Sha256.ets', () => ({cryptoFramework:{createMd:algorithm=>{
      assert.equal(algorithm,'SHA256');const md=createHash('sha256')
      return {updateSync:blob=>md.update(blob.data),digestSync:()=>({data:md.digest()})}
    }}})),
  })
  const worker=digest.computeSourcePackageSha256
  let pending, transferred
  const api=functions('sourceRuntime/SourcePackageImporter.ets',
    ['validateImportedWasmBytes','importedWasmDigestMatches','validSourceImageProcessor','validateImportedWasmBytesAsync'],{
      computeSourcePackageSha256:worker,sha256Hex:worker,taskpool:{execute:(fn,bytes)=>{
        assert.equal(fn,worker)
        transferred=structuredClone(bytes,{transfer:[bytes.buffer]})
        pending=deferred();return pending.promise
      }},
    })
  const bytes=new Uint8Array([97,98,99]), hash='ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
  for(const [declared,size,max,expected] of [[hash,3,3,true],['wrong',3,3,false],['',3,3,true],[hash,2,3,false],[hash,3,2,false]]){
    const manifest={permissions:{},runtime:{wasmSha256:declared,wasmSizeBytes:size,maxWasmBytes:max}}
    const running=api.validateImportedWasmBytesAsync(manifest,bytes)
    assert.deepEqual(Array.from(bytes),[97,98,99]);assert.notEqual(transferred.buffer,bytes.buffer)
    pending.resolve(worker(transferred));assert.equal(await running,expected)
    assert.equal(api.validateImportedWasmBytes(manifest,bytes),expected)
  }
  const failed=api.validateImportedWasmBytesAsync({runtime:{}},bytes)
  pending.reject(Error('worker unavailable'));await assert.rejects(failed,/worker unavailable/)
  assert.deepEqual(Array.from(bytes),[97,98,99])
})
test('concurrent import directories remain distinct within the same millisecond',()=>{
  const api=functions(registryFile,['newSourceImportDirectory'],{
    sourceImportSequence:0, Date:{now:()=>123}, appSourcePackagesRoot:()=>'/packages',
    joinSourceRuntimePath:(a,b)=>a+'/'+b,
  })
  const first=api.newSourceImportDirectory({}), second=api.newSourceImportDirectory({})
  assert.notEqual(first,second)
  assert.ok(first.startsWith('/packages/')); assert.ok(second.startsWith('/packages/'))
})
test('old source remains visible while probing; latest disabled state and position survive replacement',async()=>{
  const f=installFixture(), running=f.api.registerSourcePackageArchive({},new Uint8Array([1]),'source.koma','one','/packages/new')
  await new Promise(setImmediate);assert.deepEqual(f.events,['probe']);assert.equal(f.registry.lookup('one').entry,f.old)
  f.old.enabled=true;f.probe.resolve(response);assert.equal((await running).ok,true)
  assert.equal(f.registry.list()[1],f.next);assert.equal(f.next.enabled,true);assert.deepEqual(f.next.capabilities,['sourceInfo','search','pages'])
  assert.ok(f.events.indexOf('persist')<f.events.indexOf('delete:/packages/old'));assert.equal(f.events.at(-1),'notify')
})
test('disabled stays disabled and failed capability probe preserves the prior fallback semantics',async()=>{
  const f=installFixture(), running=f.api.registerSourcePackageArchive({},new Uint8Array([1]),'source.koma','one','/packages/new')
  await new Promise(setImmediate);f.probe.reject(Error('worker unavailable'));assert.equal((await running).ok,true)
  assert.equal(f.next.enabled,false);assert.equal(f.next.capabilities,undefined)
})
for(const failure of ['register','persist'])test(failure+' failure restores old position and never deletes old package',async()=>{
  const f=installFixture();if(failure==='register')f.registerFails=true;else f.persistFails=true
  const running=f.api.registerSourcePackageArchive({},new Uint8Array([1]),'source.koma','one','/packages/new')
  await new Promise(setImmediate);f.probe.resolve(response);assert.equal((await running).ok,false)
  assert.equal(f.registry.list()[1],f.old);assert.ok(f.events.includes('delete:/packages/new'));assert.ok(!f.events.includes('delete:/packages/old'));assert.ok(!f.events.includes('notify'))
})
test('writer admission stays held across capability await and releases on success',async()=>{
  const f=installFixture();let writers=0
  // Execute the real install wrapper and real registration; only the activity gate is observed.
  const api=functions(registryFile,['installFromBytes'],{BackupRestoreActivity:{runWrite:async work=>{writers++;try{return await work()}finally{writers--}}},DiagnosticLogger:{info(){}},registerSourcePackageArchive:f.api.registerSourcePackageArchive})
  const running=api.installFromBytes({},new Uint8Array([1]),'source.koma','one');await new Promise(setImmediate);assert.equal(writers,1)
  f.probe.resolve(response);assert.equal((await running).ok,true);assert.equal(writers,0)
})
test('single installed lookup preserves disabled metadata without enumerating every package',()=>{
  const entry={sourceId:'one',enabled:false};let reads=0
  const api=functions(registryFile,['getInstalledSourcePackage'],{appSourceRuntimeRegistry:{lookup:id=>({entry:id==='one'?entry:undefined}),list:()=>{throw Error('full list')}},sourcePackageFromEntry:e=>{reads++;return {id:e.sourceId,enabled:e.enabled}}})
  assert.deepEqual(api.getInstalledSourcePackage('one'),{id:'one',enabled:false});assert.equal(reads,1);assert.equal(api.getInstalledSourcePackage('missing'),undefined);assert.equal(reads,1)
})

const settingsResponseOk = functions('sourceRuntime/SourceRuntimeService.ets', ['sourceRuntimeRequestResponseOk'], {}).sourceRuntimeRequestResponseOk
const settingsReply = data => ({ok:true,operation:'get_settings',data,hostHints:{network:false}})
test('real source empty and nonempty settings do not need fixture-only content',()=>{
  for(const data of [{settings:[]},{settings:[{id:'region'}]},{items:[]}]) {
    assert.equal(settingsResponseOk('get_settings',settingsReply(data)),true)
  }
})
test('settings response validation retains operation, network and array-shape boundaries',()=>{
  const valid=settingsReply({settings:[]})
  for(const reply of [{...valid,ok:false},{...valid,operation:'search'},
    {...valid,hostHints:{network:true}},{...valid,hostHints:undefined},
    settingsReply({}),settingsReply({settings:'invalid'})]) {
    assert.equal(settingsResponseOk('get_settings',reply),false)
  }
})

// Execute the production registry, keeping native filesystem calls observable.
// The import guards and localized-name rules also come from production code.
function persistenceFixture() {
  const ark = {url:{URL:class extends URL {static parseURL(value){return new URL(value)}}}}
  const guards = evaluate('sourceRuntime/SourcePackageMetadata.ets', () => ark)
  Object.assign(guards, functions('sourceRuntime/SourcePackageImporter.ets',
    ['normalizeSourceOperationCapabilityToken','normalizeSourceOperationCapabilityTokens','validSourceWebSessionOrigins'], ark))
  const chapterOrder = evaluate('sourceRuntime/SourceChapterOrder.ets',()=>{throw Error('unexpected order dependency')})
  const requiredDecode = evaluate('sourceRuntime/SourceRequiredImageDecodeDeclaration.ets', name => {
    throw Error('unexpected decode declaration dependency ' + name)
  })
  const authentication = evaluate('sourceRuntime/SourceAuthenticationDescriptor.ets', name => {
    if (name === '@kit.ArkTS') return { url: { URL } }
    throw Error('unexpected authentication declaration dependency ' + name)
  })
  Object.assign(guards, chapterOrder, requiredDecode, authentication)
  const locale = evaluate('sourceRuntime/SourceLocale.ets', name => { throw Error('unexpected locale dependency ' + name) })
  const presentation = evaluate('sourceRuntime/SourcePresentation.ets', name => {
    if (name === './SourceLocale') return locale
    throw Error('unexpected presentation dependency ' + name)
  })
  const comments = evaluate('sourceRuntime/SourceCommentsContract.ets', name => { throw Error('unexpected comment dependency ' + name) })
  Object.assign(guards, presentation, comments)
  const names = evaluate('sourceRuntime/SourceLocalizedNames.ets', name => {
    if (name === './SourcePresentation') return presentation
    throw Error('unexpected name dependency ' + name)
  })
  const files=new Map(),reads=[],writes=[],opened=[],closed=[],directories=new Set(),unreadable=new Set();let writeFails=false
  const nativeFs={OpenMode:{READ_ONLY:0},accessSync:p=>p==='/files'||files.has(p),
    readTextSync:p=>files.get(p),statSync:p=>({size:files.get(p).length,isFile:()=>!directories.has(p)}),
    openSync:p=>{if(unreadable.has(p))throw Error('unreadable');opened.push(p);return {fd:p}},closeSync:f=>closed.push(f.fd),
    readSync:(fd,buffer)=>{reads.push(fd);const bytes=files.get(fd);new Uint8Array(buffer).set(bytes);return bytes.length},
    mkdirSync:()=>{throw Error('unexpected directory creation')}}
  const requestPolicy = evaluate('sourceRuntime/SourceRequestPolicy.ets', () => ark)
  const websitePolicy = evaluate('sourceRuntime/SourceWebsitePolicy.ets', () => ark)
  Object.assign(guards, requestPolicy, websitePolicy)
  const importerModules = {
    '@kit.ArkTS': ark, '@kit.CoreFileKit': {fileIo:nativeFs},
    '../utils/ZipRecordLayout': evaluate('utils/ZipRecordLayout.ets', () => ({})),
    './SourceRequestPolicy': requestPolicy, './SourceWebsitePolicy': websitePolicy,
    './SourceChapterOrder': chapterOrder, './SourceAuthenticationDescriptor': authentication,
    './SourceRequiredImageDecodeDeclaration': requiredDecode, './SourceLocalizedNames': names,
    './SourcePresentation': presentation, './SourceCommentsContract': comments,
    './SourcePackageMetadata': guards, './SourcePackageHashWorker': {
      computeSourcePackageSha256: bytes => require('node:crypto').createHash('sha256').update(bytes).digest('hex'),
    },
  }
  const importer = evaluate('sourceRuntime/SourcePackageImporter.ets', name => importerModules[name] ?? {})
  const api=evaluate('sourceRuntime/SourceRuntimeRegistry.ets',name=>{
    if(name==='@kit.CoreFileKit')return {fileIo:nativeFs,fileUri:{getUriFromPath:p=>'file://'+p}}
    if(name==='./SourceChapterOrder')return chapterOrder
    if(name==='./SourceRequiredImageDecodeDeclaration')return requiredDecode
    if(name==='./SourceAuthenticationDescriptor')return authentication
    if(name==='./SourceLocalizedNames')return names
    if(name==='./SourcePresentation')return presentation
    if(name==='./SourceCommentsContract')return comments
    // This fixture opens standalone registry files, without a migrated app database.
    if(name==='./SourceRegistryDatabase')return {usesSourceRegistryDatabase:()=>false}
    // Exercise the original per-entry failure contract; the real native fast path is checked below.
    if(name==='./NativeSourceRuntime')return {NativeSourceRuntime:{sourcePackageFilesMatch:()=>false}}
    if(name==='./SourcePackageMetadata')return guards
    if(name==='./SourcePackageImporter')return importer
    if(name==='../model/AppFileTextPersistence')return {writeAppTextFile:(p,text)=>{if(writeFails)throw Error('disk');writes.push({path:p,metadata:JSON.parse(text)});files.set(p,text)}}
    throw Error('unexpected registry dependency '+name)
  })
  const registry=new api.SourceRuntimeRegistry()
  function add(id,{status='imported',archive='/packages/'+id+'.koma',enabled=true}={}) {
    const bytes=new Uint8Array([1,2,3]);files.set('/packages/'+id+'.wasm',bytes)
    const input={sourceId:id,route:'source',importStatus:status,enabled,hashOk:true,network:false,wasmBytes:bytes,
      wasmPath:'/packages/'+id+'.wasm',archivePath:archive,capabilities:['sourceInfo','pages'],
      manifest:{package:{id,name:id,version:'0.1.0',language:'zh-Hant',type:'manga',nsfw:false,
        localizedNames:{'zh-Hans':'示例'},minAppVersion:'0.1.0'},
        permissions:{network:false,hostImports:[],webSessionOrigins:['https://example.org']}}}
    assert.equal(registry.register(input).ok,true);return input
  }
  return {registry,add,files,reads,writes,opened,closed,directories,unreadable,api,importer,guards,names,set writeFails(value){writeFails=value}}
}
test('new source packages require one root icon while old backups remain readable', () => {
  const { api, importer, add, files } = persistenceFixture()
  const { validateSourceArchiveDirectory } = functions('sourceRuntime/SourcePackageImporter.ets',
    ['isSafeArchiveEntryName', 'archiveEntryIsSymlink', 'validateSourceArchiveDirectory'], importer)
  const check = (...icons) => validateSourceArchiveDirectory(['manifest.json', 'source.wasm', ...icons]
    .map(name => ({ name, externalAttributes: 0, uncompressedSize: 8 })))
  assert.equal(check('icon.png'), undefined)
  assert.equal(check(), 'missing_icon')
  assert.equal(check('icon.gif', 'icon.png'), 'invalid_icon')
  assert.equal(check('sub/icon.png'), 'unsafe_archive_entry')

  const { validateSourcePackageBackupPayload: restore } = functions(registryFile,
    ['restoredSourcePackageIconBytes', 'validateSourcePackageBackupPayload'], {
      ...importer, isSourcePackageCompatible: () => true, base64ToBytes: text => Buffer.from(text, 'base64'),
    })
  const source = add('demo', { archive: '/packages/demo/source.koma' })
  const runtime = { wasmPath: 'source.wasm', wasmSha256: '', wasmSizeBytes: 3, maxWasmBytes: 3 }
  const manifest = { ...source.manifest, schemaVersion: 1, runtime, contentPolicy: {} }
  const saved = { sourceId: 'demo', version: manifest.package.version, enabled: true, manifest,
    wasmBase64: 'AQID', wasmByteCount: 3 }
  const png = { iconPngBase64: 'iVBORw0KGgo=', iconByteCount: 8 }
  const gif = { schemaVersion: 1, fileName: 'icon.gif', byteCount: 6, base64: 'R0lGODlh' }
  assert.equal(restore(saved).value.iconBytes, undefined)
  assert.equal(restore({ ...saved, ...png }).value.iconFileName, 'icon.png')
  assert.equal(restore({ ...saved, iconResource: gif }).value.iconFileName, 'icon.gif')
  for (const fields of [{ ...png, iconResource: gif }, { iconResource: { ...gif, schemaVersion: 2 } },
    { iconResource: { ...gif, fileName: 'icon.jpg' } }, { iconResource: { ...gif, fileName: '../icon.gif' } }]) {
    assert.equal(restore({ ...saved, ...fields }).reasonCode, 'invalid_icon')
  }
  const legacy = { ...manifest, runtime: { ...runtime, wasmPath: importer.SOURCE_PACKAGE_WASM_FILE } }
  assert.equal(restore({ ...saved, ...png, manifest: legacy }).reasonCode, 'invalid_icon')
  const entry = { ...source, wasmPath: '/packages/demo/package/source.wasm' }
  for (const owner of ['demo', 'other']) {
    const packageIconPath = '/packages/' + owner + '/package/icon.gif'
    files.set(packageIconPath, Buffer.from(gif.base64, 'base64'))
    assert.equal(api.sourceRuntimePackageIconPath({ ...entry, packageIconPath }),
      owner === 'demo' ? packageIconPath : undefined)
  }
})
test('Browse reads only requested icons, shares shortcut rows and revalidates the same ID on refresh', () => {
  const { registry, files, add, api } = persistenceFixture()
  const { BrowseSourceCatalog } = evaluate('viewmodel/BrowseSourceCatalog.ets', () => api)
  const catalog = new BrowseSourceCatalog()
  for (const id of ['shown', 'folded']) {
    add(id, { archive: '/packages/' + id + '/source.koma' })
    const entry = registry.lookup(id).entry
    entry.wasmPath = '/packages/' + id + '/package/source.wasm'
    entry.packageIconPath = '/packages/' + id + '/package/icon.png'
    files.set(entry.packageIconPath, new Uint8Array([1]))
  }
  const checked = []
  files.has = name => { checked.push(name); return Map.prototype.has.call(files, name) }
  assert.deepEqual(catalog.reload(registry).map(item => item.sourceId), ['shown', 'folded'])
  assert.deepEqual(checked, [])
  const row = catalog.row(registry, 'shown')
  const icon = registry.lookup('shown').entry.packageIconPath
  assert.equal(row.icon, 'file://' + icon)
  assert.equal(catalog.row(registry, 'shown'), row)
  assert.deepEqual(checked, [icon])
  catalog.reload(registry)
  assert.equal(catalog.row(registry, 'shown'), row)
  files.delete(icon)
  catalog.reload(registry)
  assert.equal(catalog.row(registry, 'shown').icon, undefined)
  registry.setEnabled('shown', false)
  assert.deepEqual(catalog.reload(registry).map(item => item.sourceId), ['folded'])
  assert.equal(catalog.row(registry, 'shown'), undefined)
})
test('cold reload uses the installed manifest over old registry fields and isolates a damaged manifest', () => {
  const f = persistenceFixture()
  const metadataPath = '/files/registry.json'
  const local = f.add('local')
  f.add('restored', {enabled:false})
  f.add('damaged')
  assert.equal(f.registry.persistImportedToAppLocalMetadata(metadataPath).ok, true)
  const saved = JSON.parse(f.files.get(metadataPath))
  const limits = [{group:'main', permits:10, periodMs:1000, hosts:['example.org']}]
  const websitePolicy = {preserveRouteCover:true}
  for (const entry of saved.entries) {
    const dir = '/packages/' + entry.sourceId + '/package'
    const bytes = f.files.get(entry.wasmPath)
    entry.wasmPath = dir + '/source.wasm'
    f.files.set(entry.wasmPath, bytes)
    if (entry.sourceId === 'local') {
      entry.manifestPath = dir + '/manifest.json'
      entry.requestLimits = [{group:'old', permits:1, periodMs:1000}]
      f.files.set(entry.manifestPath, JSON.stringify({id:entry.sourceId,name:'Local',version:entry.manifestVersion,
        requestLimits:limits,websitePolicy}))
    } else {
      entry.manifestPath = dir + '/manifest.generated.json'
      if (entry.sourceId === 'damaged') {
        entry.requestLimits = limits
        entry.websitePolicy = websitePolicy
        continue
      }
      f.files.set(entry.manifestPath, JSON.stringify({schemaVersion:1,
        package:{...local.manifest.package,id:entry.sourceId},
        runtime:{wasmPath:'source.wasm',wasmSha256:'',wasmSizeBytes:bytes.length,maxWasmBytes:bytes.length},
        permissions:{network:false,hostImports:[],requestLimits:limits,websitePolicy},
        contentPolicy:{}}))
    }
  }
  f.files.set(metadataPath, JSON.stringify(saved))
  const first = f.api.SourceRuntimeRegistry.reloadFromAppLocalMetadata(metadataPath)
  assert.equal(first.ok, true)
  for (const id of ['local','restored']) {
    assert.deepEqual(first.registry.lookup(id).entry.requestLimits, limits)
    assert.deepEqual(first.registry.lookup(id).entry.websitePolicy, websitePolicy)
  }
  assert.equal(first.registry.lookup('restored').entry.enabled, false)
  const damaged = first.registry.lookup('damaged').entry
  assert.equal(damaged.enabled, true)
  assert.equal(f.api.sourceRuntimeEntryEnabled(damaged), false)
  assert.equal(damaged.requestLimits, undefined)
  assert.equal(first.registry.persistImportedToAppLocalMetadata(metadataPath).ok, true)
  const next = JSON.parse(f.files.get(metadataPath))
  assert(next.entries.every(entry => entry.requestLimits === undefined && entry.websitePolicy === undefined))
  const second = f.api.SourceRuntimeRegistry.reloadFromAppLocalMetadata(metadataPath)
  assert.equal(second.ok, true)
  assert.deepEqual(second.registry.lookup('local').entry.requestLimits, limits)
})

test('installed projection retains the exact existing metadata while excluding staged, unarchived and removed sources',()=>{
  const f=persistenceFixture();f.add('keep',{enabled:false});f.add('removed');f.add('staged',{status:'staged'});f.add('unarchived',{archive:undefined})
  // Explicitly represent an admitted source without an archive (the normal helper supplies one).
  f.registry.lookup('unarchived').entry.archivePath=undefined
  const expected=persistenceFixture();expected.add('keep',{enabled:false});expected.registry.persistToAppLocalMetadata('/files/registry.json')
  const before=f.registry.list().slice()
  const result=f.registry.persistImportedToAppLocalMetadata('/files/registry.json','removed')
  assert.equal(result.ok,true);assert.equal(result.persistedSourceCount,1)
  assert.deepEqual(f.writes,expected.writes);assert.deepEqual(f.reads,[]);assert.deepEqual(f.opened,['/packages/keep.wasm']);assert.deepEqual(f.closed,f.opened)
  assert.deepEqual(f.registry.list(),before);assert.equal(f.registry.lookup('keep').entry,before[0])
  assert.equal(f.writes[0].metadata.entries[0].enabled,false)
})
for(const failure of ['missingPath','missingFile','wrongSize'])test('installed projection retains '+failure+' validation before writing',()=>{
  const f=persistenceFixture();f.add('one');const entry=f.registry.lookup('one').entry
  if(failure==='missingPath')entry.wasmPath=undefined
  if(failure==='missingFile')f.files.delete(entry.wasmPath)
  if(failure==='wrongSize')f.files.set(entry.wasmPath,new Uint8Array([1,2]))
  const result=f.registry.persistImportedToAppLocalMetadata('/files/registry.json')
  assert.equal(result.ok,false);assert.equal(result.reasonCode,{missingPath:'missing_wasm_path',missingFile:'wasm_missing',wrongSize:'wasm_byte_count_mismatch'}[failure])
  assert.equal(f.writes.length,0);assert.equal(f.registry.count(),1)
})
test('projection write errors propagate to the existing rollback owner without mutating live entries',()=>{
  const f=persistenceFixture();f.add('one');const entry=f.registry.lookup('one').entry;f.writeFails=true
  assert.throws(()=>f.registry.persistImportedToAppLocalMetadata('/files/registry.json'),/disk/)
  assert.equal(f.registry.lookup('one').entry,entry);assert.deepEqual(f.reads,[]);assert.deepEqual(f.closed,f.opened)
})
test('persisting a full installed registry checks file descriptors without reading all WASM bytes; cold reload still reads them',()=>{
  const f=persistenceFixture();for(let n=0;n<69;n++)f.add('source'+n,{enabled:n%2===0})
  assert.equal(f.registry.persistImportedToAppLocalMetadata('/files/registry.json').persistedSourceCount,69)
  assert.equal(f.reads.length,0);assert.equal(f.opened.length,69);assert.deepEqual(f.closed,f.opened)
  const restored=f.api.SourceRuntimeRegistry.reloadFromAppLocalMetadata('/files/registry.json')
  assert.equal(restored.ok,true);assert.equal(restored.reloadedSourceCount,69);assert.equal(f.reads.length,69)
  assert.deepEqual(restored.registry.list().map(e=>[e.sourceId,e.enabled]),f.registry.list().map(e=>[e.sourceId,e.enabled]))
})
for(const failure of ['directory','unreadable'])test('metadata commit rejects '+failure+' before publishing and closes opened descriptors',()=>{
  const f=persistenceFixture();f.add('one');f[failure==='directory'?'directories':'unreadable'].add('/packages/one.wasm')
  assert.throws(()=>f.registry.persistImportedToAppLocalMetadata('/files/registry.json'),failure==='directory'?/regular/:/unreadable/)
  assert.equal(f.writes.length,0);assert.deepEqual(f.closed,f.opened);assert.equal(f.registry.count(),1)
})

test('native metadata batch checks real readable files, symlinks, sizes and failures without leaking descriptors',()=>{
  const temp=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'koma-native-file-checks-'))
  try {
    const run=require('node:child_process').execFileSync, binary=path.join(temp,'check')
    run('c++',['-std=c++17','-I',path.join(__dirname,'../entry/src/main/cpp'),
      path.join(__dirname,'native/source_package_file_checks_test.cpp'),'-o',binary],{stdio:'pipe'})
    run(binary,[temp],{stdio:'pipe'})
  } finally { fs.rmSync(temp,{recursive:true,force:true}) }
})
test('app persistence uses the admitted registry projection without reconstructing or hashing all WASM bytes',()=>{
  const calls=[]
  const api=functions(registryFile,['persistInstalledSources'],{
    appSourceRuntimeRegistry:{persistImportedToAppLocalMetadata:(...args)=>{calls.push(args);return {ok:true}}},
    appSourceMetadataPath:()=>'/files/registry.json',
    SourceRuntimeRegistry:class {constructor(){throw Error('duplicate registry')}},
    manifestFromRegistryEntry:()=>{throw Error('recomputed all source hashes')}})
  api.persistInstalledSources({},'removed');assert.deepEqual(calls,[['/files/registry.json','removed']])
})

// Run the real manager method so local imports preserve the same row-update
// boundary as remote installs. No ArkUI rendering is simulated by this check.
function localImportMethod(globals, methodName='importPackage') {
  const source=fs.readFileSync(path.join(root,'pages/SourcePackageManagerPage.ets'),'utf8')
  const tree=ts.createSourceFile('manager',source.replace('export struct SourcePackageManagerPage','export class SourcePackageManagerPage'),ts.ScriptTarget.Latest,true)
  const owner=tree.statements.find(n=>ts.isClassDeclaration(n)&&n.name?.text==='SourcePackageManagerPage')
  const methods=owner.members.filter(n=>ts.isMethodDeclaration(n)&&[methodName,'refreshCommittedPackage','packageInstallFailureReason'].includes(n.name.getText(tree)))
  assert.ok(methods.length)
  const code=ts.transpileModule('class Manager {'+methods.map(n=>n.getText(tree)).join('\n')+'} exports.Manager=Manager',{
    compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText
  const exports={};new Function('exports',...Object.keys(globals),code)(exports,...Object.values(globals))
  return exports.Manager
}
test('checked batch updates publish the installed DTO version and refresh only successful rows before final reconciliation',async()=>{
  const calls=[],statuses=[]
  const Manager=localImportMethod({t:k=>k,tf:(k,...values)=>[k,...values],
    DiagnosticLogger:{error(){},exception(){}}},'updateCheckedPackages')
  const manager=new Manager()
  const one={id:'one',version:'1',enabled:false},two={id:'two',version:'1',enabled:true}
  // A retained Computed index describes the current frame until ArkUI renders.
  // The registry transaction has already committed the new DTO at completion.
  manager.installedPackage=id=>id==='one'?one:id==='two'?two:undefined
  manager.sourceIndexBatchBusy=()=>false
  manager.checkedUpdateStatuses=['one','two','removed'].map(sourceId=>({sourceId,
    remoteEntry:{id:sourceId,version:'2'},remoteIndexUrl:'https://index.example/index.json'}))
  manager.updateAvailableFor=()=>true;manager.context=()=>({});manager.showToast=()=>{};manager.sourceReasonText=reason=>reason
  manager.sourceIndexService={installPackage:async(_url,entry)=>{
    calls.push('install:'+entry.id);return entry.id==='one'?{ok:true}:{ok:false,reasonCode:'network_error'}
  }}
  manager.refreshInstalledPackage=id=>{calls.push('row:'+id);return {...one,version:'2'}}
  manager.reload=()=>calls.push('reconcile')
  manager.setUpdateStatus=status=>statuses.push(status)
  await manager.updateCheckedPackages()
  assert.equal(statuses.find(s=>s.sourceId==='one').localVersion,'2','use the committed DTO, not the previous frame')
  assert.equal(statuses.find(s=>s.sourceId==='two').status,'failed')
  assert.equal(statuses.find(s=>s.sourceId==='two').localVersion,'1')
  assert.deepEqual(calls,['install:one','row:one','install:two','reconcile'])
  assert.equal(manager.statusText,'source_pkg_batch_update_done,1,1,1 · network_error')
  assert.equal(manager.indexInstallBusy,false);assert.equal(manager.updateInstallSourceId,'')
})
test('single installed-row refresh preserves localized ordering, fallback and neighboring row identities',()=>{
  const names=functions('sourceRuntime/SourceLocalizedNames.ets',
    ['hasUnpairedSurrogate','normalizeSourceLocalizedNames','resolveSourceLocalizedName'],{})
  const order=functions('sourceRuntime/SourceListOrder.ets',['compareSourceNames'],{})
  const previous={id:'target',name:'Old',enabled:false}
  const replacement={id:'target',name:'Beta',localizedNames:{'zh-Hans':'Alpha','zh-Hant':'Zulu',en:'Same'},enabled:false}
  const neighbor={id:'neighbor',name:'Zulu',localizedNames:{'zh-Hans':'Zulu','zh-Hant':'Alpha',en:'same'},enabled:true}
  const fallback={id:'fallback',name:'Middle',localizedNames:{en:' invalid '},enabled:true}
  const Manager=localImportMethod({...names,...order,getInstalledSourcePackage:id=>id==='target'?replacement:undefined,
    appSourceSettingsStore:{loadForSource:()=>({region:'one'})},DiagnosticLogger:{info(){}}},'refreshInstalledPackage')
  for(const [locale,expected] of [['zh-Hans',['target','fallback','neighbor']],['zh-Hant',['neighbor','fallback','target']],
    ['en',['fallback','neighbor','target']],['invalid!',['target','fallback','neighbor']]]) {
    const manager=new Manager();manager.packages=[neighbor,previous,fallback];manager.languageState={effectiveLocale:locale}
    manager.sourceSheetSourceId='target';manager.savedSettingCounts={neighbor:2};manager.settingsValidationStatuses=[]
    manager.settingsSourceReloads={};manager.settingsReloadRevision=1
    manager.managerCache={recordInstalledPackage(){}}
    manager.publishSourceSettings=()=>{};manager.reloadInstalledPackageSettings=async()=>{}
    manager.refreshInstalledPackage('target')
    assert.deepEqual(manager.packages.map(source=>source.id),expected)
    assert.equal(manager.packages.find(source=>source.id==='target'),replacement)
    assert.equal(manager.packages.find(source=>source.id==='neighbor'),neighbor)
    assert.equal(manager.packages.find(source=>source.id==='fallback'),fallback)
    assert.equal(manager.sourceSheetRetainedSource,replacement);assert.equal(replacement.enabled,false)
    assert.deepEqual(manager.savedSettingCounts,{neighbor:2,target:1})
    const snapshot=manager.packages;manager.refreshInstalledPackage('missing');assert.equal(manager.packages,snapshot)
  }
})
test('cached index ordering off the UI thread preserves locale fallback and tie order',()=>{
  const names=functions('sourceRuntime/SourceLocalizedNames.ets',
    ['hasUnpairedSurrogate','normalizeSourceLocalizedNames','resolveSourceLocalizedName'],{})
  const {orderSourceIndexLabelsTask}=functions('sourceRuntime/SourceIndexMetadataWorker.ets',
    ['orderSourceIndexLabelsTask'],names)
  const entries=[
    {id:'target',name:'Beta',localizedNames:{'zh-Hans':'Alpha','zh-Hant':'Zulu',en:'Same'}},
    {id:'neighbor',name:'Zulu',localizedNames:{'zh-Hans':'Zulu','zh-Hant':'Alpha',en:'same'}},
    {id:'fallback',name:'Middle',localizedNames:{en:' invalid '}},
  ]
  for(const [locale,expected] of [['zh-CN',['target','fallback','neighbor']],['zh-TW',['neighbor','fallback','target']],
    ['en',['fallback','neighbor','target']],['invalid!',['target','fallback','neighbor']]]) {
    assert.deepEqual(orderSourceIndexLabelsTask(entries,locale).map(index=>entries[index].id),expected)
  }
})

test('browse ordering resolves each enabled name once while preserving locale order and DTO identities',()=>{
  const names=functions('sourceRuntime/SourceLocalizedNames.ets',
    ['hasUnpairedSurrogate','normalizeSourceLocalizedNames','resolveSourceLocalizedName'],{})
  const order=functions('sourceRuntime/SourceListOrder.ets',['compareSourceNames'],{})
  const catalog = evaluate('model/SourceCatalogPresentation.ets', name => {
    throw Error('unexpected catalog presentation dependency ' + name)
  })
  const source=fs.readFileSync(path.join(root,'pages/BrowsePage.ets'),'utf8')
  const tree=ts.createSourceFile('browse',source.replace('export struct BrowsePage','export class BrowsePage'),ts.ScriptTarget.Latest,true)
  const owner=tree.statements.find(n=>ts.isClassDeclaration(n)&&n.name?.text==='BrowsePage')
  const getters=owner.members.filter(n=>ts.isGetAccessor(n)&&['orderedCatalog','enabledRuntimeSources'].includes(n.name.getText(tree)))
  const code=ts.transpileModule('class Browse {'+getters.map(n=>n.getText(tree)).join('\n')+'} exports.Browse=Browse',{
    compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText
  let calls=0
  const exports={};new Function('exports','compareSourceNames','resolveSourceLocalizedName',
    'sourceMatchesCatalogFilters','sourceMatchesCatalogSearch','Computed',code)(exports,
    order.compareSourceNames,(...args)=>{calls++;return names.resolveSourceLocalizedName(...args)},
    catalog.sourceMatchesCatalogFilters,catalog.sourceMatchesCatalogSearch,()=>{})
  const a={sourceId:'target',displayName:'Beta',localizedNames:{'zh-Hans':'Alpha','zh-Hant':'Zulu',en:'Same'},enabled:true}
  const b={sourceId:'neighbor',displayName:'Zulu',localizedNames:{'zh-Hans':'Zulu','zh-Hant':'Alpha',en:'same'},enabled:true}
  const c={sourceId:'fallback',displayName:'Middle',localizedNames:{en:' invalid '},enabled:true}
  const hidden={sourceId:'disabled',displayName:'First',enabled:false}
  const inputs=[b,hidden,a,c],page=new exports.Browse();page.installedSources=inputs
  page.catalogFilters={filtersForCatalog:()=>({rating:'all'})};page.chrome={search:{query:''}}
  for(const [locale,expected] of [['zh-Hans',['target','fallback','neighbor']],['zh-Hant',['neighbor','fallback','target']],
    ['en',['fallback','neighbor','target']],['invalid!',['target','fallback','neighbor']]]) {
    page.languageState={effectiveLocale:locale};calls=0
    const result=page.enabledRuntimeSources
    assert.deepEqual(result.map(x=>x.sourceId),expected)
    assert.equal(calls,3,'only the three enabled sources need name resolution')
    assert.ok(result.every(x=>inputs.includes(x)));assert.deepEqual(inputs,[b,hidden,a,c])
  }
})
for(const outcome of ['installed','cancelled','failed','exception','notice-declined'])test('local archive '+outcome+' retains its declared update boundary',async()=>{
  const events=[],pending=deferred()
  let picks=0
  const { SourcePackageLocalImport } = evaluate('sourceRuntime/SourcePackageLocalImport.ets', name => {
    if (name === './SourceRuntimeAppRegistry') return {
      pickSourcePackageArchives: async () => {
        picks++
        return outcome === 'cancelled' ? [] : ['picked.koma']
      },
      getInstalledSourcePackage: () => undefined,
    }
    if (name === './SourceIndexService') return { SourceIndexService: class {
      installLocalArchive(uri) { assert.equal(uri,'picked.koma');return pending.promise }
    } }
    if (name === '../viewmodel/SourcePackageManagerCache') return { appSourcePackageManagerCache: { recordInstalledPackage(){} } }
    if (name === '../diagnostics/DiagnosticLogger') return { DiagnosticLogger: { exception(){} } }
    throw Error('unexpected local archive dependency ' + name)
  }, { ObservedV2: klass => klass, Trace: () => {} })
  const Manager=localImportMethod({t:k=>k,tf:(k,r)=>k+':'+r,requireSourceUseNotice:async()=>outcome!=='notice-declined'})
  const manager=new Manager();manager.busy=false;manager.context=()=>({});manager.showToast=()=>{}
  manager.getUIContext=()=>({});manager.settingsRouteActive=true;manager.batch={}
  manager.localImport=new SourcePackageLocalImport()
  manager.sourceReasonText=x=>x;manager.reload=()=>events.push('reload')
  manager.refreshInstalledPackage=id=>{events.push('single:'+id);return {id}}
  const work=manager.importPackage();await new Promise(setImmediate)
  if(outcome!=='cancelled'&&outcome!=='notice-declined'){
    assert.equal(manager.busy,true);assert.deepEqual(events,[])
    if(outcome==='exception')pending.reject(Error('read'))
    else pending.resolve(outcome==='installed'?{ok:true,id:'one'}:{ok:false,reasonCode:'invalid'})
  }
  await work;assert.equal(manager.busy,false)
  assert.equal(picks,outcome==='notice-declined'?0:1)
  assert.deepEqual(events,outcome==='installed'?['single:one']:outcome==='cancelled'||outcome==='notice-declined'?[]:['reload'])
})


test('local multi-select skips non-koma and continues after a broken archive', async () => {
  const installed = []
  const cached = []
  const { SourcePackageLocalImport } = evaluate('sourceRuntime/SourcePackageLocalImport.ets', name => {
    if (name === './SourceRuntimeAppRegistry') return {
      pickSourcePackageArchives: async () => ['a.koma', 'b.zip', 'bad.koma', 'old.koma-source', 'c.koma'],
      getInstalledSourcePackage: id => ({ id })
    }
    if (name === './SourceIndexService') return { SourceIndexService: class {
      async installLocalArchive(uri) {
        installed.push(uri)
        if (uri === 'bad.koma') throw Error('read')
        return { ok: true, id: uri }
      }
    } }
    if (name === '../viewmodel/SourcePackageManagerCache') return {
      appSourcePackageManagerCache: { recordInstalledPackage(source) { cached.push(source.id) } }
    }
    if (name === '../diagnostics/DiagnosticLogger') return { DiagnosticLogger: { exception() {} } }
    throw Error(name)
  }, { ObservedV2: klass => klass, Trace: () => {} })
  const importer = new SourcePackageLocalImport()
  const results = await importer.run({})
  assert.deepEqual(installed, ['a.koma', 'bad.koma', 'c.koma'])
  assert.deepEqual(cached, ['a.koma', 'c.koma'])
  assert.deepEqual(Array.from(results, item => item.ok), [true, false, false, false, true])
  assert.equal(importer.busy, false)
})

test('declared homepage survives real registry persistence/reload while session origins remain unchanged',()=>{
  const f=persistenceFixture(), input=f.add('one')
  f.registry.remove('one');input.manifest.package.homepage='https://website.example/comics/?type=all#list'
  assert.equal(f.registry.register(input).ok,true)
  const before=f.registry.lookup('one').entry
  assert.equal(f.registry.listInstalledSourceSummaries()[0].homepage,input.manifest.package.homepage)
  assert.equal(f.registry.persistImportedToAppLocalMetadata('/files/registry.json').ok,true)
  const result=f.api.SourceRuntimeRegistry.reloadFromAppLocalMetadata('/files/registry.json')
  assert.equal(result.ok,true);const after=result.registry.lookup('one').entry
  assert.equal(after.packageHomepage,before.packageHomepage)
  assert.deepEqual(after.webSessionOrigins,['https://example.org'])
  assert.equal(after.network,false);assert.equal(after.enabled,before.enabled)
  // The old metadata shape remains reloadable; invalid optional navigation metadata is ignored.
  const document=f.writes[0].metadata
  delete document.entries[0].packageHomepage;f.files.set('/files/registry.json',JSON.stringify(document))
  assert.equal(f.api.SourceRuntimeRegistry.reloadFromAppLocalMetadata('/files/registry.json').ok,true)
  document.entries[0].packageHomepage='javascript:alert(1)';f.files.set('/files/registry.json',JSON.stringify(document))
  const legacy=f.api.SourceRuntimeRegistry.reloadFromAppLocalMetadata('/files/registry.json')
  assert.equal(legacy.ok,true);assert.equal(legacy.registry.lookup('one').entry.packageHomepage,undefined)
})

test('flat package homepage survives import normalization and backup projection without adding permissions',()=>{
 const f=persistenceFixture()
 const parser=functions('sourceRuntime/SourcePackageImporter.ets',[
  'isPlainObject','nonEmptyString','optionalPackageMetadataText','packageMetadataValueInvalid',
  'optionalBoolean','optionalNumber','optionalStringArray','parseSourceRepoPackageManifest'],{
   ...f.guards,...f.names,SOURCE_PACKAGE_WASM_MAX_BYTES:131072,SOURCE_REPO_PACKAGE_WASM_FILE:'source.wasm'})
 const raw={id:'one',name:'One',version:'0.1.0',lang:'zh',homepage:'https://website.example/comics/?type=all#latest'}
 const manifest=parser.parseSourceRepoPackageManifest(JSON.stringify(raw),3)
 assert.equal(manifest.package.homepage,raw.homepage);assert.deepEqual(manifest.permissions.webSessionOrigins,[])
 assert.equal(manifest.permissions.network,false)
 for(const homepage of [undefined,42,'javascript:alert(1)']){
  const legacy=parser.parseSourceRepoPackageManifest(JSON.stringify({...raw,homepage}),3)
  assert.ok(legacy);assert.equal(legacy.package.homepage,undefined)
 }
 const input=f.add('one');f.registry.remove('one');input.manifest=manifest
 assert.equal(f.registry.register(input).ok,true)
 const backup=functions('sourceRuntime/SourcePackageBackupExport.ets',['manifestWasmPathFromRegistryEntry','manifestFromRegistryEntry'],{
  ...f.guards,...f.names,SOURCE_REPO_PACKAGE_WASM_FILE:'source.wasm',SOURCE_PACKAGE_WASM_FILE:'fixture.wasm',sha256Hex:()=>''})
 const restored=backup.manifestFromRegistryEntry(f.registry.lookup('one').entry)
 assert.equal(restored.package.homepage,raw.homepage);assert.deepEqual(restored.permissions.webSessionOrigins,[])
})


test('explicit chapter chronology survives normalized import, metadata cold reload and backup; invalid values never admit',()=>{
 const f=persistenceFixture()
 const parser=functions('sourceRuntime/SourcePackageImporter.ets',[
  'isPlainObject','nonEmptyString','optionalPackageMetadataText','packageMetadataValueInvalid',
  'optionalBoolean','optionalNumber','optionalStringArray','parseSourceRepoPackageManifest'],{
   ...f.guards,...f.names,SOURCE_PACKAGE_WASM_MAX_BYTES:131072,SOURCE_REPO_PACKAGE_WASM_FILE:'source.wasm'})
 const raw={id:'one',name:'One',version:'0.1.6',lang:'zh',chapterOrder:'newest_first'}
 const manifest=parser.parseSourceRepoPackageManifest(JSON.stringify(raw),3)
 assert.equal(manifest.package.chapterOrder,'newest_first')
 const input=f.add('one');f.registry.remove('one');input.manifest=manifest
 assert.equal(f.registry.register(input).ok,true)
 assert.equal(f.registry.persistImportedToAppLocalMetadata('/files/registry.json').ok,true)
 const cold=f.api.SourceRuntimeRegistry.reloadFromAppLocalMetadata('/files/registry.json')
 assert.equal(cold.ok,true);assert.equal(cold.registry.lookup('one').entry.chapterOrder,'newest_first')
 const admitted=functions('sourceRuntime/SourceRuntimeRegistry.ets',['sourceChapterOrderFor'],{appSourceRuntimeRegistry:cold.registry})
 assert.equal(admitted.sourceChapterOrderFor('one'),'newest_first');assert.equal(admitted.sourceChapterOrderFor('missing'),undefined)
 const backup=functions('sourceRuntime/SourcePackageBackupExport.ets',['manifestWasmPathFromRegistryEntry','manifestFromRegistryEntry'],{
  ...f.guards,...f.names,SOURCE_REPO_PACKAGE_WASM_FILE:'source.wasm',SOURCE_PACKAGE_WASM_FILE:'fixture.wasm',sha256Hex:()=>''})
 assert.equal(backup.manifestFromRegistryEntry(cold.registry.lookup('one').entry).package.chapterOrder,'newest_first')
 for(const chapterOrder of ['oldest_first',undefined]){
  assert.equal(parser.parseSourceRepoPackageManifest(JSON.stringify({...raw,chapterOrder}),3).package.chapterOrder,chapterOrder)
 }
 for(const chapterOrder of ['guess',null,42,{},[]]){
  assert.equal(parser.parseSourceRepoPackageManifest(JSON.stringify({...raw,chapterOrder}),3),undefined)
  const document=JSON.parse(f.files.get('/files/registry.json'));document.entries[0].chapterOrder=chapterOrder
  f.files.set('/files/registry.json',JSON.stringify(document))
  assert.equal(f.api.SourceRuntimeRegistry.reloadFromAppLocalMetadata('/files/registry.json').ok,false)
 }
})

test('required features gate the actual package through cold reload and backup, optional features never lift a version floor',()=>{
 const f=persistenceFixture()
 const parser=functions('sourceRuntime/SourcePackageImporter.ets',[
  'isPlainObject','nonEmptyString','optionalPackageMetadataText','packageMetadataValueInvalid',
  'optionalBoolean','optionalNumber','optionalStringArray','parseSourceRepoPackageManifest'],{
   ...f.guards,...f.names,SOURCE_PACKAGE_WASM_MAX_BYTES:131072,SOURCE_REPO_PACKAGE_WASM_FILE:'source.wasm'})
 const raw={id:'one',name:'One',version:'0.1.6',lang:'zh',minAppVersion:'1.8.3',
  requiredHostFeatures:['source_image_input_v1','source_required_image_decode_wasm_v1'],optionalHostFeatures:['unknown_v1']}
 const parse=extra=>parser.parseSourceRepoPackageManifest(JSON.stringify({...raw,...extra}),3)
 for(const value of [null,'x',{},[42],[''],['foo','foo'],['unknown_v1']])assert.equal(parse({requiredHostFeatures:value}),undefined)
 const input=f.add('one');f.registry.remove('one');input.manifest=parse({})
 assert.equal(f.registry.register(input).ok,true)
 assert.equal(f.registry.persistImportedToAppLocalMetadata('/files/registry.json').ok,true)
 const cold=f.api.SourceRuntimeRegistry.reloadFromAppLocalMetadata('/files/registry.json')
 const backup=functions('sourceRuntime/SourcePackageBackupExport.ets',['manifestWasmPathFromRegistryEntry','manifestFromRegistryEntry'],{
  ...f.guards,...f.names,SOURCE_REPO_PACKAGE_WASM_FILE:'source.wasm',SOURCE_PACKAGE_WASM_FILE:'fixture.wasm',sha256Hex:()=>''})
 const p=backup.manifestFromRegistryEntry(cold.registry.lookup('one').entry).package
 assert.deepEqual(p.requiredHostFeatures,raw.requiredHostFeatures);assert.deepEqual(p.optionalHostFeatures,raw.optionalHostFeatures)
 const supported=(features,version='1.8.2')=>functions(registryFile,['isSourcePackageCompatible','compareSourcePackageVersions'],{
  ...f.guards,installFeatures:new Set(features),sourcePackageAppVersion:version}).isSourcePackageCompatible
 assert.equal(supported(raw.requiredHostFeatures)(p.minAppVersion,p.requiredHostFeatures),true)
 assert.equal(supported(raw.requiredHostFeatures.slice(1),'9.0.0')(p.minAppVersion,p.requiredHostFeatures),false)
 assert.equal(supported(raw.requiredHostFeatures)(p.minAppVersion,parse({requiredHostFeatures:undefined}).package.requiredHostFeatures),false)
 assert.equal(supported([])('1.8.2'),true)
})

if (process.env.KOMA_OFFLINE_MATRIX === '1') test('offline archive registration, manifest validation and share roundtrip', async () => {
  const f = persistenceFixture()
  const target = path.resolve(__dirname, '../examples/offline-source/target')
  const extract = (file, name) => require('node:child_process').execFileSync('unzip', ['-p', path.join(target, file), name])
  for (const file of ['offline-example.koma', 'offline-capabilities-v2.koma']) {
    const raw = JSON.parse(extract(file, 'manifest.json'))
    const wasmBytes = new Uint8Array(extract(file, 'source.wasm'))
    const manifestPath = '/packages/manifest.json', wasmPath = '/packages/source.wasm'
    const read = text => {
      f.files.set(manifestPath, text)
      return f.importer.readInstalledSourcePackageManifest(manifestPath, wasmPath, wasmBytes, raw.id, raw.version)
    }
    const manifest = read(JSON.stringify(raw))
    assert.ok(manifest, file)
    assert.equal(f.importer.validateRestoredSourcePackage(manifest, wasmBytes), undefined)
    assert.ok(read(f.importer.sourceRepoManifestForShare(manifest, raw.icon)))
    assert.equal(read(JSON.stringify({ ...raw, requiredHostFeatures: [false] })), undefined)
    if (raw.optionalHostFeatures?.includes(settingsV2.SETTINGS_V2)) {
      assert.equal(read(JSON.stringify({ ...raw, capabilities: { operations: ['pages'] } })), undefined)
    }
    const { instance: { exports: wasm } } = await WebAssembly.instantiate(wasmBytes)
    const ptr = wasm.koma_source_info()
    const size = new DataView(wasm.memory.buffer, ptr).getUint32(8, true)
    const response = JSON.parse(Buffer.from(wasm.memory.buffer, ptr + 16, size))
    wasm.koma_source_free(ptr)
    const probe = functions(registryFile, ['detectSourceRuntimeCapabilities', 'sourceInfoCapabilityToken'], {
      runSourceOperationFromValidatedBytesAsync: async () => response, Date,
    })
    const capabilities = await probe.detectSourceRuntimeCapabilities(raw.id, wasmBytes)
    assert.ok(capabilities.includes('pages'))
    assert.equal(f.registry.register({ sourceId: raw.id, route:'source', importStatus:'imported', enabled:true,
      hashOk:true, network:false, wasmBytes, wasmPath, manifest, capabilities }).ok, true)
    const installed = f.registry.lookup(raw.id).entry
    assert.equal(installed.capabilities.includes('settings'), response.data.capabilities.settings)
    assert.equal(installed.capabilities.includes('home'), false)
  }
})
