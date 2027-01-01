// Static policy only. Protocol/backup behavior runs separately on the actual host modules.
const { execFileSync } = require('node:child_process')
const fs = require('node:fs')
const path = require('node:path')
const { createHash } = require('node:crypto')
const fingerprint = s => createHash('sha256').update(s).digest('hex').slice(0, 20)
// Reviewed non-runtime selectors and legacy fixture dispatch only. No path-wide
// exclusions for tests: changing a reviewed line requires another review.
const reviewed = new Map([
  ['test_source_index_progressive.cjs', ['9a47d770bac9b763b434']],
  ['StartupDataMigration.ets', ['49c81eef81fcb8b0155d']],
  ['MangaDetailPage.ets', ['745c9e279ccc38895b8d']],
  ['test_chapter_management.cjs', ['67e1d8fde04ccc7f255a']],
  ['test_chapter_order_model_service.cjs', ['e5ff83d96fab4255095d']],
  ['test_chapter_order_tidy.cjs', ['0c911e137e3dc538b227']],
  ['test_library_update_concurrency.cjs', ['109ef3c403da2d140600', '6f422962e9988fadca4d']],
  ['test_manga_migration_matching.cjs', ['0cc7a1d796537bbf4d8f']],
  ['test_source_install_worker.cjs', ['f517dcca671e7a9cee33', '8a345c7ff789cffd316e']],
  ['test_source_pica_channel.cjs', ['6a21d0d056360a02e9f0', '736ab91761b108cd25bc']],
  ['test_source_web_sessions.cjs', ['433cfdd12c95a80dbdc9']],
])
const root = path.resolve(__dirname, '..')
const fixtures = ['manifest.json', 'capabilities-v2.json'].map(file =>
  JSON.parse(fs.readFileSync(path.join(root, 'examples/offline-source', file))))
const forbidden = fixtures.flatMap(f => [f.id, f.name])
const selector = /(?:\b(?:sourceId|sourceName|sourceRuntimeId|manifestId|manifestName|manifestVersion|packageVersion|sourceVersion|sourceUrl|baseUrl|homepage|domain|hostname|hostName|sourceLabel|settingsSourceId|sourceDomain|sourceHost|sourceHomepage|sourcePackageVersion|sourceDisplayName|sourceTitle)|(?:\bsource|\bmanifest(?:\.package)?|\bsourceInfo|\bpackage|\bprovider)(?:\?\.|\.)(?:id|name|title|label|url|version|host)|\b(?:field|descriptor|option|setting|row|item)\.(?:label|description|title|displayLabel))\b/i
const literal = /['"\x60]([^'"\x60\n]+)['"\x60]/
function checkExpression(expr, file) {
  expr = expr.replace(/typeof\s+[\w.]+/g, 'type')
  if (/sourceRuntime|[Ss]ource|[Rr]oute|[Nn]avigation/.test(file) &&
      /\burl(?:\.pathname|\.href)?\s*(?:\.(?:includes|startsWith|endsWith|indexOf|match|search)\s*\(\s*|[!=]==?\s*)['"\x60](?!https?:\/\/['"\x60]|file:|['"\x60]|\/['"\x60])[^'"\x60]+['"\x60]/i.test(expr)) return true
  if (!selector.test(expr)) return false
  const source = expr.replace(/typeof\s+[\w.]+/g, 'type').replace(/(['"])(?:sourceId|sourceName|domain)\1/g, 'key')
  const token = /([\w.]+)\s*(?:===?|!==?|>=?|<=?)\s*['"\x60]([^'"\x60]+)['"\x60]/g
  for (const [, key, value] of source.matchAll(token)) {
    if (selector.test(key) && !value.startsWith('preferences/') && value !== 'mihon:') return true
  }
  for (const [, key] of source.matchAll(/['"\x60][^'"\x60]+['"\x60]\s*(?:===?|!==?)\s*([\w.]+)/g)) {
    if (selector.test(key)) return true
  }
  for (const [, key, value] of source.matchAll(/([\w.]+)\.(?:includes|startsWith|endsWith|indexOf|match|search|localeCompare|has)\s*\(\s*['"\x60]([^'"\x60]+)['"\x60]/g)) {
    if (selector.test(key) && !['mihon:', 'https://', 'http://', 'www.'].includes(value) && /[\p{L}\d]/u.test(value)) return true
  }
  return /\/[a-z0-9\p{Script=Han}][\w.\\-]+\/[ig]*\.test\s*\(/iu.test(source) ||
    /\[\s*['"][^'"]+['"].*?\]\.includes\(/.test(source) && !source.includes("'constructor', 'prototype'")
}
function scan(file, source) {
  const failures = []
  const resources = file.endsWith('/element/string.json')
  const lines = resources ? JSON.parse(source).string.filter(item => /^source_/.test(item.name))
    .map(item => item.value) : source
    .replace(/((?:[!=]==?|>=?|<=?|\.)[ \t]*|(?:startsWith|endsWith|includes|indexOf)\(\s*)\r?\n\s*/g, '$1')
    .replace(/\r?\n\s*(?=[!=]==?|\.(?:startsWith|endsWith|includes|indexOf))/g, ' ')
    .split('\n')
  let switched = false
  for (const [index, line] of lines.entries()) {
    const s = line.trim()
    // Equality in an expectation reads a fixture. Conditional dispatch inside
    // a test implementation is still checked.
    if (file.startsWith('scripts/') && /^assert\.\w+\(/.test(s) && !s.includes(' ? ')) continue
    if (s.startsWith('//') || s.startsWith('*') || !s) continue
    const sample = forbidden.some(key => s.includes(key))
    if (!sample && reviewed.get(path.basename(file))?.includes(fingerprint(s))) continue
    if (/^switch\s*\(/.test(s)) switched = selector.test(s)
    if (s === '}') switched = false
    const branch = switched && /^case /.test(s) && literal.test(s)
    const expression = s.replace(/\[['"](\w+)['"]\]/g, '.$1').replace(/\?\./g, '.')
      .replace(/\.(?:toLowerCase|toUpperCase|trim)\(\)/g, '').replace(/^(?:if|while)\s*\(/, '')
    const choice = !file.includes('/readerTranslation/') && expression.split(/&&|\|\||\s+\?\s+|[;{}]|=>/).some(part =>
      checkExpression(part.replace(/\)\s*(?:return|throw).*$/, '').replace(/\)\s*$/, ''), file))
    if (sample || branch || choice || (resources && s !== 'https://example.com/index.json' && /https?:\/\/[\w.-]+\/\S+/.test(s))) {
      failures.push(file + ':' + (index + 1))
    }
  }
  return failures
}
if (require.main === module) {
  const entries = execFileSync('git', ['ls-files', '-co', '--exclude-standard', '-z', '--',
    'entry/src/main/ets', 'entry/src/main/resources', 'entry/src/test', 'entry/src/ohosTest', 'scripts'],
  { cwd: root, maxBuffer: 16 * 1024 * 1024 }).toString().split('\0')
  const issues = []
  for (const file of entries) {
    if (!/\.(?:ets|ts|cjs|mjs|js)$|\/element\/string\.json$/.test(file)) continue
    const full = path.join(root, file)
    if (!fs.existsSync(full) || full === __filename) continue
    issues.push(...scan(file, fs.readFileSync(full, 'utf8')))
  }
  if (issues.length) {
    console.error('Source-specific dispatch or resource requires review\n' + issues.join('\n'))
    process.exitCode = 1
  } else console.log('Source specialization gate passed')
}
module.exports = { scan }
