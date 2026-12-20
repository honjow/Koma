const { createHash, randomUUID } = require('node:crypto')
const { readFileSync } = require('node:fs')
const { resolve } = require('node:path')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = resolve(__dirname, '..', 'entry/src/main/ets')
const read = path => readFileSync(resolve(root, path), 'utf8')
const parse = source => ts.createSourceFile('fixture.ts', source, ts.ScriptTarget.Latest, true, ts.ScriptKind.TS)
function evaluate(source, globals) {
  const output = ts.transpileModule(source, { compilerOptions: {
    target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS,
  } }).outputText
  const exports = {}
  new Function('exports', ...Object.keys(globals), output)(exports, ...Object.values(globals))
  return exports
}
function enums(file) {
  const ast = parse(read(file))
  return evaluate(ast.statements.filter(ts.isEnumDeclaration).map(node => node.getText(ast)).join('\n'), {})
}
const globals = {
  AppStrings: { get: key => key },
  buffer: { from: (value, encoding) => Buffer.from(Uint8Array.from(Buffer.from(value, encoding)).buffer) },
  util: { generateRandomUUID: randomUUID,
    Base64Helper: class { decodeSync(value) { return new Uint8Array(Buffer.from(value, 'base64')) } } },
  sha256Hex: value => createHash('sha256').update(value).digest('hex'),
  appMembership: { hasProAccess: () => false },
  DiagnosticLogger: { error() {}, warn() {} },
  ...evaluate(read('model/BackupRestoreActivity.ets'), {}),
  console: { info() {}, warn() {}, error() {} },
  ...enums('model/ComicModels.ets'),
  ...enums('remote/KomgaModels.ets'),
  ...enums('remote/WebDavModels.ets'),
  ...enums('remote/OpdsModels.ets'),
}
const withoutImports = source => source.replace(/import[\s\S]*?from '[^']+'\n/g, '')
Object.assign(globals, evaluate(withoutImports(read('JwtExpiry.ets')), globals))
Object.assign(globals, evaluate(read('remote/LocalNameQuery.ets'), globals))
Object.assign(globals, evaluate(withoutImports(read('remote/LocalNameRequest.ets')), globals))
Object.assign(globals, evaluate(read('remote/PrivateLibraryRequest.ets'), globals))
Object.assign(globals, evaluate(withoutImports(read('remote/SuwayomiModels.ets')), globals))
Object.assign(globals, evaluate(withoutImports(read('remote/SuwayomiClient.ets')), globals))
Object.assign(globals, evaluate(withoutImports(read('remote/KomgaClient.ets')), globals))
Object.assign(globals, evaluate(withoutImports(read('model/PrivateLibraryFeedback.ets')), globals))
Object.assign(globals, evaluate(withoutImports(read('remote/WebDavClient.ets')), globals))
const normalizers = ['KavitaClient', 'OpdsParser'].map(file => {
  const ast = parse(read(`remote/${file}.ets`))
  return ast.statements.filter(node => ts.isFunctionDeclaration(node) && /^normalize.*(?:BaseUrl|RootUrl)$/.test(node.name.text))
    .map(node => node.getText(ast)).join('\n')
}).join('\n')
function serverRuntime(adapters = {}) {
  return evaluate(`${normalizers}\n${withoutImports(read('model/RemoteServerStore.ets'))}`, { ...globals, ...adapters })
}

module.exports = { globals, read, withoutImports, evaluate, serverRuntime }
