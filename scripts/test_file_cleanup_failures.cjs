const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.resolve(__dirname, '../entry/src/main/ets')

function functions(file, names, globals) {
  const source = fs.readFileSync(path.join(root, file + '.ets'), 'utf8')
  const tree = ts.createSourceFile(file, source, ts.ScriptTarget.Latest, true)
  const body = names.map(name => {
    const declaration = tree.statements.find(node => ts.isFunctionDeclaration(node) && node.name?.text === name)
    assert.ok(declaration, name)
    return declaration.getText(tree).replace(/@Concurrent\s*/g, '')
  }).join('\n')
  const code = ts.transpileModule(body + `\nexports.worker = ${names.at(-1)}`, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const out = {}
  new Function('exports', ...Object.keys(globals), code)(out, ...Object.values(globals))
  return out.worker
}

test('nested archive copy closes the destination if closing the source fails', async () => {
  const closed = []
  let opened = 0
  const io = { OpenMode: { READ_ONLY: 1, WRITE_ONLY: 2, CREATE: 4, TRUNC: 8 },
    open: async () => ({ fd: ++opened }), copyFile: async () => {},
    close: async file => { closed.push(file.fd); if (file.fd === 1) throw Error('source close failed') } }
  const copy = functions('import/ArchiveExtractionService', ['copyNestedArchive'], { fs: io })
  await assert.rejects(copy('/input', '/output'), /source close failed/)
  assert.deepEqual(closed, [1, 2])
})

test('download cover closes its file and removes a temporary copy if image release fails', async () => {
  const actions = []
  const io = { OpenMode: { READ_ONLY: 1 }, access: async () => true, open: async () => ({ fd: 7 }),
    copyFile: async () => {}, rename: async () => { throw Error('rename failed') },
    close: async file => { actions.push('close:' + file.fd) }, unlink: async name => { actions.push('unlink:' + name) } }
  const image = { createImageSource: () => ({ getImageInfo: async () => ({ size: { width: 1, height: 1 } }),
    release: async () => { actions.push('release'); throw Error('image release failed') } }) }
  const save = functions('model/OfflineDownloadCover', ['exists', 'saveCoverFile'], {
    fs: io, image, DOWNLOAD_METADATA_DIR_NAME: 'metadata',
  })
  await assert.rejects(save('/work', '/original'), /image release failed/)
  assert.deepEqual(actions, ['release', 'close:7', 'unlink:/work/metadata/cover.tmp'])
})

test('downloaded image bytes are not published as complete when closing the file fails', () => {
  let stats = 0
  const io = { OpenMode: { WRITE_ONLY: 1, CREATE: 2, TRUNC: 4 }, openSync: () => ({ fd: 7 }),
    writeSync: (_fd, bytes) => bytes.byteLength, closeSync: () => { throw Error('close failed') },
    statSync: () => { stats++; return { size: 4 } } }
  const write = functions('model/OfflineDownloadService', ['writeDownloadPageBytesWorker'], {
    fs: io, createOfflineDownloadStableByteHash: () => 'hash',
  })
  assert.throws(() => write('/page', new ArrayBuffer(4)), /close failed/)
  assert.equal(stats, 0, 'file size alone cannot prove a failed close completed')
  io.writeSync = () => { throw Error('write failed') }
  assert.throws(() => write('/page', new ArrayBuffer(4)), /write failed/)
  assert.equal(stats, 0)
  io.writeSync = (_fd, bytes) => bytes.byteLength
  io.closeSync = () => {}
  assert.equal(write('/page', new ArrayBuffer(4)).size, 4)
  assert.equal(stats, 1)
})
