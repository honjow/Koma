// Inventory the first-party runtime, including other modules outside entry.
// Check both names and dynamic producers. A new unresolved site needs review
// even when the owning file already has other approved stores.
const fs = require('node:fs')
const path = require('node:path')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ??
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const repo = path.resolve(__dirname, '..')
function* runtimeFiles(dir = repo) {
  for (const item of fs.readdirSync(dir, { withFileTypes: true })) {
    if (item.name.startsWith('.') || ['oh_modules', 'build', 'third_party', 'vendor', 'node_modules', 'scripts', 'docs', 'examples'].includes(item.name)) continue
    const file = path.join(dir, item.name)
    if (item.isDirectory()) yield* runtimeFiles(file)
    else if (/\.(ets|ts|js)$/.test(file) && !file.endsWith('.d.ts')) yield file
  }
}
function inventory(files = runtimeFiles()) {
  const paths = new Set(), assets = new Set(), tables = new Set()
  for (const file of files) {
    const raw = fs.readFileSync(file, 'utf8')
    const owner = path.relative(repo, file).replace(/^entry\/src\/main\/ets\//, '')
    if (!/filesDir|cacheDir|fileIo|\.openSync|\.writeFile|\.sqlite|\.cfg|\.xml|\.json|\.db|\.rdb|\.log|\.dat|\.bin|\.txt|AssetStore|Tag\.ALIAS|(?:ALTER|CREATE)\s+(?:VIRTUAL\s+)?(?:TEMP(?:ORARY)?\s+)?TABLE/i.test(raw)) continue
    const tree = ts.createSourceFile(file, raw, ts.ScriptTarget.Latest, true, ts.ScriptKind.TS)
    const literals = new Map()
    function collect(node) {
      if (ts.isVariableDeclaration(node) && node.initializer) literals.set(node.name.getText(tree), node.initializer)
      ts.forEachChild(node, collect)
    }
    collect(tree)
    const strings = (node, depth = 0) => {
      if (!node || depth > 6) return []
      if (ts.isStringLiteralLike(node) || ts.isTemplateHead(node) || ts.isTemplateMiddle(node) || ts.isTemplateTail(node)) return [node.text]
      if (ts.isIdentifier(node)) return strings(literals.get(node.text), depth + 1)
      if (ts.isCallExpression(node)) return node.arguments.flatMap(v => strings(v, depth + 1))
      const result = []
      ts.forEachChild(node, child => { result.push(...strings(child, depth + 1)) })
      return result
    }
    function visit(node) {
      if (ts.isStringLiteralLike(node) || ts.isTemplateHead(node) || ts.isTemplateTail(node)) {
        const value = node.text
        if (/^[./\w-]+\.(?:jsonl?|sqlite3?|db|rdb|dat|log|bin|txt|cfg|conf|ini|xml|proto|pb|cbor|csv|store|settings|json5|yaml|toml|blob)$/i.test(value) && !value.startsWith('../')) {
          paths.add(value.replace(/^\//, ''))
        }
        const renamed = /\bALTER\s+TABLE\s+\w+\s+RENAME\s+TO\s+(\w+)/i.exec(value)
        if (renamed && !renamed[1].endsWith('_previous')) tables.add(renamed[1])
        const ddl = /\bCREATE\s+(?:VIRTUAL\s+)?(?:TEMP(?:ORARY)?\s+)?TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?["\x60\[]?([\w]*)/i.exec(value)
        if (ddl) {
          const ref = node.parent.right
          if (ddl[1]) tables.add(ddl[1].toLowerCase())
          else if (owner === 'model/UserDataDatabase.ets' && ref?.text === 'name') {
            for (const table of strings(literals.get('READER_SCOPE_TABLES'))) { tables.add(table); tables.add(table + '_local') }
          } else if (owner === 'sourceRuntime/SourceSubscriptionStorage.ets' && ref?.text === 'table') {
            strings(literals.get('SUBSCRIPTION_TABLES')).forEach(v => tables.add(v))
          } else {
            const names = strings(ref)
            if (!names.length) throw Error('Unresolved RDB table in ' + owner + ': ' + node.parent.getText(tree))
            for (const name of names) tables.add(name)
          }
        }
      }
      if (ts.isArrayLiteralExpression(node) && node.elements.length === 2 &&
          /(?:^|\.)ALIAS$/.test(node.elements[0].getText(tree))) {
        const names = strings(node.elements[1])
        if (names.length) names.forEach(name => assets.add(name))
        if (!ts.isStringLiteralLike(node.elements[1])) assets.add(owner + ':' + node.elements[1].getText(tree))
      }
      if (ts.isCallExpression(node) && node.arguments.length >= 2 &&
          /(?:^|\.)ALIAS$/.test(node.arguments[0].getText(tree))) {
        const arg = node.arguments[1]
        const names = strings(arg).filter(v => v.length > 2)
        names.forEach(name => assets.add(name))
        if (!ts.isStringLiteralLike(arg)) assets.add(owner + ':' + arg.getText(tree))
      }
      if (ts.isStringLiteralLike(node) && raw.includes('AssetStoreKit') &&
          /^koma[.-]/.test(node.text) && /ALIAS|PREFIX/.test(node.parent.name?.getText(tree) ?? '')) assets.add(node.text)
      if (ts.isIdentifier(node) && /^(filesDir|cacheDir)$/.test(node.text)) {
        let parent = node.parent
        if (ts.isPropertyAccessExpression(parent)) parent = parent.parent
        if (ts.isTemplateSpan(parent)) parent = parent.parent
        if (ts.isBinaryExpression(parent) && parent.operatorToken.kind === ts.SyntaxKind.PlusToken ||
            ts.isTemplateExpression(parent) || ts.isCallExpression(parent) && /(?:join|path)/i.test(parent.expression.getText(tree))) {
          while (ts.isBinaryExpression(parent.parent) && parent.parent.operatorToken.kind === ts.SyntaxKind.PlusToken) parent = parent.parent
          const values = strings(parent)
          const computed = v => {
            if (ts.isBinaryExpression(v)) return computed(v.left) || computed(v.right)
            if (ts.isTemplateExpression(v)) return v.templateSpans.some(span => computed(span.expression))
            if (ts.isCallExpression(v)) return v.arguments.some(computed)
            return !ts.isStringLiteralLike(v) && !/(?:^|\.)(filesDir|cacheDir)$/.test(v.getText(tree))
          }
          if (computed(parent) || !values.some(value => /[\w.-]/.test(value))) {
            paths.add(node.text + '/dynamic:' + owner + ':' + parent.getText(tree).replace(/\s+/g,' '))
          }
          for (const value of values) {
            const full = value.replace(/^\/+|\/+$/g, '')
            if (/^[\w.-]+(?:\/[\w.-]+)+$/.test(full)) paths.add(node.text + '/' + full)

            const name = value.replace(/^\//,'').split('/')[0]
            if (name && /^[\w.-]+$/.test(name) && !['.', '..', 'cacheDir', 'filesDir'].includes(name)) paths.add(node.text + '/' + name)
          }
        }
      }
      ts.forEachChild(node, visit)
    }
    visit(tree)
  }
  return { paths: [...paths].sort(), assets: [...assets].sort(), tables: [...tables].sort() }
}
function checkStorage(policy, actual = inventory()) {
  const errors = []
  const check = (domain, groups) => {
    const expected = groups.flatMap(group => Object.values(policy[group]).flat())
    for (const name of actual[domain]) if (!expected.includes(name)) errors.push('Unclassified ' + domain + ': ' + name)
    for (const name of new Set(expected)) {
      if (expected.indexOf(name) !== expected.lastIndexOf(name)) errors.push('Duplicate ' + domain + ': ' + name)
      if (!actual[domain].includes(name)) errors.push('Stale ' + domain + ': ' + name)
    }
  }
  check('paths', ['backedUpFiles', 'deviceOnlyFiles', 'cacheFiles'])
  check('assets', ['encryptedBackupAssets', 'deviceOnlyAssets'])
  check('tables', ['backedUpTables', 'syncRuntimeTables', 'cacheTables'])
  if (errors.length) throw new Error(errors.join('\n'))
  console.log('Backup storage inventory passed:', actual.paths.length, 'paths,', actual.assets.length, 'asset bindings,', actual.tables.length, 'tables')
}

// Eight v5 tables only exist on the database rename path. Supply empty
// predecessor tables so the real migration creates their destination schemas.
async function openInventoryDatabase({ rdb, ports }, context) {
  const previous = await rdb.relationalStore.getRdbStore(context, { name: 'koma-user-data.db' })
  previous.version = 5
  for (const name of ['local_data_migrations', 'search_history', 'library_document', 'library_works',
    'library_chapters', 'library_memberships', 'library_lists', 'reading_works', 'reading_chapter_states',
    'reading_local_records']) previous.executeSync('CREATE TABLE ' + name + ' (unused INTEGER)')
  const db = await ports['./UserDataDatabase'].openUserDataDatabase(context)
  // Subscriptions are split lazily on first use, after the database upgrade.
  await ports['../sourceRuntime/SourceSubscriptionStorage'].loadSourceSubscriptionPreferences(context)
  return db
}

function tableInfo(db, name) {
  if (!/^[a-z0-9_]+$/.test(name)) throw Error('Invalid table: ' + name)
  const cursor = db.querySqlSync('PRAGMA table_info(' + name + ')')
  const fields = []
  try {
    while (cursor.goToNextRow()) fields.push({ name: cursor.getString(1), pk: cursor.getLong(5) })
  } finally { cursor.close() }
  if (!fields.length) throw Error('Missing backup table: ' + name)
  return fields
}

function checkColumns(db, policy) {
  const { backedUpTables, backedUpTableColumns: portable, deviceOnlyTableColumns: local } = policy
  const errors = []
  let count = 0, excluded = 0
  for (const table of new Set([...Object.keys(portable), ...Object.keys(local)])) {
    if (!backedUpTables.includes(table)) errors.push('Unknown backup table: ' + table)
  }
  for (const table of backedUpTables) {
    const actual = tableInfo(db, table).map(f => f.name)
    const device = local[table]?.split(' ') ?? []
    const expected = [...(portable[table]?.split(' ') ?? []), ...device]
    count += actual.length
    excluded += device.length
    for (const column of actual) {
      if (!expected.includes(column)) errors.push('Unclassified column: ' + table + '.' + column)
    }
    for (const column of expected) {
      if (!actual.includes(column)) errors.push('Stale column: ' + table + '.' + column)
      if (expected.indexOf(column) !== expected.lastIndexOf(column)) errors.push('Duplicate column: ' + table + '.' + column)
    }
  }
  if (errors.length) throw Error(errors.join('\n'))
  return { tables: backedUpTables.length, columns: count, deviceOnly: excluded }
}
module.exports = { inventory, checkStorage, runtimeFiles, openInventoryDatabase, tableInfo, checkColumns }
