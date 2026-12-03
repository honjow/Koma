const fs = require('node:fs')
const path = require('node:path')

module.exports = function loadReaderCancellation(ts) {
  const file = path.join(__dirname, '../third_party/reader-kit/reader-core/src/main/ets/ReaderSession.ets')
  const source = ts.createSourceFile(file, fs.readFileSync(file, 'utf8'), ts.ScriptTarget.Latest, true)
  const declaration = source.statements.find(statement => ts.isClassDeclaration(statement) &&
    statement.name?.text === 'ReaderCancellation')
  const code = ts.transpileModule(declaration.getText(source), {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  }).outputText
  const exports = {}
  new Function('exports', code)(exports)
  return exports
}
