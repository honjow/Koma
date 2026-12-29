const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const src = fs.readFileSync('entry/src/main/ets/model/MangaMigrationMatching.ets', 'utf8')
const code = ts.transpileModule(src, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText
const result = {}; new Function('exports', code)(result)
const { migrationSearchQueries: queries, chooseMigrationCandidate: choose, latestMigrationChapter: latest } = result
const item = title => ({ id: title, sourceId: 's', title })
test('reference query cleanup and deduplication preserve short foreign names', () => {
  assert.deepEqual(queries('Dragon Ball (Color Edition)', true), ['dragon ball', 'dragon'])
  assert.deepEqual(queries('葬送', true), ['葬送'])
  assert.deepEqual(queries('葬送のフリーレン', true), ['葬送のフリーレン'])
  assert.deepEqual(queries('这是一个中文漫画标题', true), ['这是一个中文漫画标题'])
  assert.deepEqual(queries('!!!', true), ['!!!'])
  assert.deepEqual(queries('   ', true), [])
  assert.deepEqual(queries('Dragon Ball', false), ['Dragon Ball'])
})
test('multiple results choose highest eligible similarity; single-query singleton follows reference', () => {
  assert.equal(choose('Dragon Ball', [item('Dragon B'), item('Dragon Ball'), item('Unrelated')], false).title, 'Dragon Ball')
  assert.equal(choose('Dragon Ball', [item('unrelated')], false).title, 'unrelated')
  assert.equal(choose('Dragon Ball', [item('x'), item('y')], false), undefined)
  assert.equal(choose('Dragon Ball', [item('x')], true), undefined)
  assert.equal(choose('葬送のフリーレン', [item('葬送のフリーレン'), item('別の漫画')], true).title, '葬送のフリーレン')
  assert.equal(choose('这是一个中文漫画标题', [item('其他作品'), item('这是一个中文漫画标题')], true).title, '这是一个中文漫画标题')
})
test('latest chapter considers finite numbers only and does not invent a value', () => {
  assert.equal(latest([{chapterNumber: 2.5}, {}, {chapterNumber: 12}, {chapterNumber: NaN}]), 12)
  assert.equal(latest([{}, {chapterNumber: Infinity}]), undefined)
})

test('page matching consumes similarity, source priority and the latest-chapter option', async () => {
  const page = fs.readFileSync('entry/src/main/ets/pages/MangaMigrationPage.ets', 'utf8').replace('export struct MangaMigrationPage', 'export class MangaMigrationPage')
  const ast = ts.createSourceFile('migration.ts', page, ts.ScriptTarget.Latest, true)
  const owner = ast.statements.find(n => ts.isClassDeclaration(n) && n.name?.text === 'MangaMigrationPage')
  const method = owner.members.find(n => n.name?.getText(ast) === 'match').getText(ast)
  const js = ts.transpileModule('exports.Subject = class { ' + method + ' }', {
    compilerOptions: { target: ts.ScriptTarget.ES2020 } }).outputText
  const requested = [], prepared = [], exports = {}
  new Function('exports', 'chooseMigrationCandidate', 'migrationSearchQueries', 'latestMigrationChapter', js)(
    exports, choose, queries, latest)
  const subject = Object.assign(new exports.Subject(), { active: true, stage: 'matches', matchingRun: 1,
    generations: new Map(), prepared: new Map(), deepSearch: false, prioritizeChapters: false,
    selected: () => [{ sourceId: 'a' }, { sourceId: 'b' }],
    updateRow(_id, update) { Object.assign(this.row, update) }, failureText: e => e.message,
    provider: { sourceId: row => row.sourceRuntimeId, search: async sourceId => {
      requested.push(sourceId)
      return { manga: ['Something unrelated', 'Dragon Ball'].map(title => ({ id: sourceId + title, sourceId, title })) }
    }, prepare: async (_comic, manga) => {
      prepared.push(manga.id)
      return { comic: { chapters: [{ chapterNumber: manga.sourceId === 'a' ? 5 : 20 }] } }
    } } })
  subject.row = { comic: { id: 'old', title: 'Dragon Ball', sourceRuntimeId: 'old', remoteResourceId: 'old' } }
  await subject.match(subject.row, 1)
  assert.deepEqual(requested, ['a']); assert.deepEqual(prepared, ['aDragon Ball'])
  assert.equal(subject.row.target.sourceId, 'a')
  requested.length = 0; prepared.length = 0; subject.prioritizeChapters = true
  await subject.match(subject.row, 1)
  assert.deepEqual(requested, ['a', 'b']); assert.equal(subject.row.target.sourceId, 'b')
  requested.length = 0; subject.stage = 'search'
  await subject.match(subject.row, 1)
  assert.deepEqual(requested, ['a', 'b']); assert.equal(subject.row.state, 'ready')
})

function migrationSubject(services = {}) {
  const page = fs.readFileSync('entry/src/main/ets/pages/MangaMigrationPage.ets', 'utf8').replace('export struct MangaMigrationPage', 'export class MangaMigrationPage')
  const ast = ts.createSourceFile('migration.ts', page, ts.ScriptTarget.Latest, true)
  const owner = ast.statements.find(n => ts.isClassDeclaration(n) && n.name?.text === 'MangaMigrationPage')
  const methods = owner.members.filter(n => ['chapterSummary', 'handleTitleCommand', 'runMatches', 'updateRow', 'skip', 'readySelection', 'commit',
    'stopAliases', 'retryAliases', 'matchAliases', 'aliasLanguage', 'localAi', 'inspect', 'refreshDraft'].includes(n.name?.getText(ast)))
    .map(n => n.getText(ast).replace(/@Monitor\([^\n]*\)\s*/, '')).join('\n')
  const js = ts.transpileModule('exports.Subject = class { ' + methods + ' }', {
    compilerOptions: { target: ts.ScriptTarget.ES2020 } }).outputText
  const exports = {}
  const deps = { controlFeedback: () => ({}), chooseMigrationCandidate: choose, latestMigrationChapter: latest,
    textAiFailure: (ui, error) => { throw error }, ...services }
  new Function('exports', ...Object.keys(deps), js)(exports, ...Object.values(deps))
  return Object.assign(new exports.Subject(), { aliasRun: 0, provider: {},
    getUIContext: () => ({ getHostContext() {}, animateTo: (_, change) => change() }) })
}

test('chapter summary keeps spaces breakable only around the separator', () => {
  const strings = JSON.parse(fs.readFileSync('entry/src/main/resources/zh_CN/element/string.json', 'utf8')).string
  const page = migrationSubject({ s: key => strings.find(entry => entry.name === key).value })
  assert.equal(page.chapterSummary(125, 121), '125\u00a0章 · 最新\u00a0121\u00a0话')
})

test('retry-failed title action preserves ready, skipped and completed matches', async () => {
  const processed = [], retained = { id: 'chosen' }
  const subject = Object.assign(migrationSubject(), { active: true, stage: 'matches', matchingRun: 0,
    prepared: new Map(), generations: new Map(), syncChrome() {}, committing: false, handledCommandSeq: 0, chrome: { commandSeq: 1, command: 'retryFailed', busy: false },
    rows: ['ready', 'failed', 'skipped', 'done'].map(state => ({ comic: { id: state }, state, target: retained })),
    match: async row => { processed.push(row.comic.id) } })
  subject.handleTitleCommand(); await new Promise(setImmediate)
  assert.deepEqual(processed, ['failed'])
  assert.equal(subject.rows[0].state, 'ready'); assert.equal(subject.rows[0].target, retained)

  // A later queue slot can be skipped while both workers are in flight.
  subject.rows = ['1', '2', '3'].map(id => ({ comic: { id }, state: 'idle' }))
  const matching = subject.runMatches(subject.rows)
  subject.skip(subject.rows[2])
  await matching
  assert.deepEqual(processed, ['failed', '1', '2'])
  assert.equal(subject.rows[2].state, 'skipped')

  // A result arriving after confirmation is never silently included.
  const written = []
  Object.assign(subject, { provider: { distinctDestinations: true }, onBusyChanged() {}, onLibraryChanged() {} })
  for (const row of subject.rows) {
    subject.prepared.set(row.comic.id, { comic: { id: 'new-' + row.comic.id },
      async commit() { written.push(row.comic.id); return { targetComicId: 'new-' + row.comic.id } } })
  }
  subject.rows[0].state = 'ready'
  const accepted = subject.readySelection()
  subject.rows[1].state = 'ready'
  await subject.commit(true, accepted)
  assert.deepEqual(written, ['1'])
  assert.equal(subject.rows[1].state, 'ready')
})

test('alias retry packs only failures, uses the language code, ignores skipped work and waits for confirmation', async () => {
  const batches = [], commits = [], ranks = []
  const subject = migrationSubject({
    TitleAliasAiService: { async generateBatch(_, books, hint) {
      batches.push([books.length, hint])
      if (batches.length === 1) subject.skip(subject.rows[2])
      return books.map(book => book.title)
    } },
    rankAliasesForTarget: (book, code) => { ranks.push(code); return ['alias-' + book] },
  })
  Object.assign(subject, { active: true, stage: 'matches', readProgress: true, syncChrome() {}, onBusyChanged() {},
    rows: Array.from({ length: 13 }, (_, i) => ({ comic: { id: String(i), title: String(i) }, state: i ? 'failed' : 'done' })),
    prepared: new Map(), generations: new Map(), selected: () => [{ sourceId: 's', language: '英语', languageCode: 'en' }],
    provider: { sourceId: () => 'old', search: async (_, alias) => ({ manga: [item(alias)] }),
      prepare: async (comic, target) => ({ comic: { id: target.id, chapters: [] },
        inspectReadPlan: () => ({ inspection: { unmatched: [{}] } }),
        async commit(options, current, approved) { commits.push([comic.id, approved?.get('a')]); return {} } }) } })
  await subject.retryAliases(subject.rows)
  assert.deepEqual(batches, [[10, 'en'], [2, 'en']])
  assert.deepEqual(ranks, Array(11).fill('en'))
  assert.equal(subject.rows[2].state, 'skipped')
  assert.equal(subject.rows[1].alias, 'alias-1')
  assert.equal(subject.rows[1].unmatched, 1)
  assert.equal(subject.readySelection().size, 11)
  assert.deepEqual(commits, [])
  subject.rows[1].approved = new Map([['a', 'x']])
  await subject.commit(true)
  assert.deepEqual(commits[0], ['1', 'x'])
  assert.ok(commits.slice(1).every(([, value]) => value === undefined))
  subject.rows[1].state = 'failed'
  subject.provider.prepare = async () => { subject.stopAliases(); return { comic: {} } }
  await subject.retryAliases([subject.rows[1]])
  assert.equal(subject.rows[1].state, 'failed')
  assert.equal(subject.aliasBusy, false)
})

test('a failed write preserves the approved draft for the same target only', async () => {
  const approved = new Map([['a', 'b']])
  const target = { sourceId: 'A', id: 't' }
  const row = { comic: { id: '1' }, state: 'ready', target, approved }
  const subject = Object.assign(migrationSubject(), { active: true, readProgress: true, rows: [row],
    prepared: new Map([['1', { comic: { id: 't' }, async commit() { throw new Error('write failed') } }]]),
    failureText: error => error.message, syncChrome() {}, onBusyChanged() {} })
  await subject.commit(true)
  assert.equal(row.state, 'failed')
  subject.updateRow('1', { state: 'searching', target })
  subject.updateRow('1', { state: 'ready', target: { ...target } })
  assert.equal(row.approved, approved)
  subject.prepared.set('1', { inspectReadPlan: () => ({
    target: { chapters: [{ id: 'b' }] }, inspection: { unmatched: [{ id: 'a' }], occupiedTargetIds: new Set(['b']) }
  }) })
  subject.updateRow('1', { state: 'ready', target })
  assert.equal(row.approved.size, 0)
  row.approved = new Map([['a', 'b']])
  subject.updateRow('1', { state: 'searching', target: { ...target, sourceId: 'B' } })
  assert.equal(row.approved, undefined)
})
