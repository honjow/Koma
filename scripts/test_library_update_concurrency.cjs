const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { resolve } = require('node:path')
const { setImmediate: tick } = require('node:timers/promises')
const { test } = require('node:test')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const source = (name) => readFileSync(resolve(__dirname, '../entry/src/main/ets/model', name + '.ets'), 'utf8')

function compile(text, dependencies) {
  const { outputText } = ts.transpileModule(text, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  })
  const module = { exports: {} }
  new Function('require', 'module', 'exports', outputText)((name) => {
    assert.ok(Object.hasOwn(dependencies, name), 'Unexpected dependency: ' + name)
    return dependencies[name]
  }, module, module.exports)
  return module.exports
}

const serviceFile = ts.createSourceFile('LibraryUpdateService.ts', source('LibraryUpdateService'),
  ts.ScriptTarget.Latest, true, ts.ScriptKind.TS)
const report = compile(source('LibraryUpdateReport'), {})
const strings = { AppStrings: { get: key => key, format: (key, value) => key + value } }
const automationPolicy = compile(source('LibraryAutomationPolicy'), {
  './ReaderChapterSequence': compile(source('ReaderChapterSequence'), {
    './ChapterSortOrder': compile(source('ChapterSortOrder'), {}),
  }),
  './ComicReleaseSchedule': compile(source('ComicReleaseSchedule'), {}),
})

const models = compile(source('ComicModels'), {})
const server = compile(source('../remote/SuwayomiModels'), {
  '../model/ComicModels': models, './PrivateLibraryRequest': compile(source('../remote/PrivateLibraryRequest'), {}),
})
const backup = compile(source('BackupRestoreActivity'), {})
function makeCheck() {
  const serviceClass = serviceFile.statements.find(node => node.name?.text === 'LibraryUpdateService')
  const methods = serviceClass.members.filter(node => [
    'checkLibraryUpdates', 'checkComic', 'checkComicContent', 'checkSuwayomiComic', 'skippedResult',
  ].includes(node.name?.text))
  const helpers = serviceFile.statements.filter(node => [
    'providerKindForComic', 'createLibraryUpdateStableHash',
    'sourceKeyForComic', 'safeLibraryUpdateSourceKey', 'applyPreparedLibraryUpdate',
  ].includes(node.name?.text))
  const settings = serviceFile.statements.filter(node => ts.isVariableStatement(node))
  const { ParallelCheck } = compile(`
    const { AppStrings, BackupRestoreActivity, ComicSourceKind, sameComicIdentity, copyComicShell, assignComicSourceCover,
      newlyAddedChapterIds, summarizeResults, safeLibraryUpdateFailureCode, estimateComicUpdateSchedule,
      suwayomiComic, suwayomiId, retainSuwayomiChapters } = require('fixture')
    ${helpers.map(node => node.getText(serviceFile)).join('\n')}
    ${settings.map(node => node.getText(serviceFile)).join('\n')}
    export class ParallelCheck { ${methods.map(node => node.getText(serviceFile)).join('\n')} }
  `, { fixture: { ...strings, ...report, ...models, ...backup, ...automationPolicy, ...server,
    ...compile(source('ComicReleaseSchedule'), {}) } })
  return new ParallelCheck()
}

test('library updates overlap sources, preserve writeback, and drain failures', async () => {
  const comics = ['b1', 'c1', 'd1', 'e1', 'f1', 'a1', 'a2', 'a3', 'b2'].map(id => ({
    id, sourceRuntimeId: id[0], chapterCount: 1, chapters: [{ id: 'existing' }],
  }))
  const live = new Map(comics.map(comic => [comic.id, comic]))
  const pending = new Map()
  const started = []
  const persisted = []
  const update = makeCheck()
  update.libraryStore = { listComicSummaries: () => comics, getComic: id => live.get(id), getComicSummary: id => live.get(id),
    upsertComic: comic => live.set(comic.id, comic) }
  update.persistenceService = {
    persistExistingWorks: (works) => { persisted.push(works) },
  }
  update.checkComic = (comic, stage) => {
    started.push(comic.id)
    return new Promise((resolve, reject) => { pending.set(comic.id, { resolve, reject, stage, comic }) })
  }
  const finish = (id, status = 'unchanged', newChapter = 'new') => {
    const check = pending.get(id)
    const chapters = status === 'updated' ? [...check.comic.chapters, { id: newChapter }] : check.comic.chapters
    if (status === 'updated') check.stage({ ...check.comic, chapters, chapterCount: chapters.length }, check.comic)
    check.resolve({ comicId: id, providerKind: 'source_runtime', sourceKey: id[0],
      status, previousChapterCount: 1, newChapterCount: chapters.length })
    pending.delete(id)
    return tick()
  }

  const batch = update.checkLibraryUpdates()
  assert.deepEqual(started, ['a1', 'b1', 'c1', 'd1', 'e1'])
  live.delete('a3')
  live.set('b2', { ...live.get('b2'), sourceRuntimeId: 'd' })
  await finish('b1', 'failed')
  assert.deepEqual(started, ['a1', 'b1', 'c1', 'd1', 'e1', 'f1'])
  await finish('d1', 'updated')
  live.set('d1', { ...live.get('d1'), title: 'Edited while other sources are running' })
  assert.deepEqual(live.get('d1').chapters.map(chapter => chapter.id), ['existing'])
  assert.equal(persisted.length, 0)
  await finish('e1')
  await finish('f1')
  await finish('c1')
  await finish('a1')
  assert.equal(started.at(-1), 'a2')
  await finish('a2')
  const summary = await batch
  assert.deepEqual(summary.results.map(item => item.comicId), comics.map(comic => comic.id))
  assert.equal(summary.failedCount, 1)
  assert.equal(summary.skippedCount, 2)
  assert.deepEqual(persisted, [[live.get('d1')]])
  assert.equal(live.get('d1').title, 'Edited while other sources are running')
  assert.deepEqual(summary.results.find(item => item.comicId === 'd1').addedChapterIds, ['new'])

  // A failure can drain existing network requests without blocking a restore or publishing their results.
  const failedBatch = update.checkLibraryUpdates()
  const rejection = assert.rejects(failedBatch, /fixture unexpected failure/)
  pending.get('a1').reject(new Error('fixture unexpected failure'))
  await tick()
  backup.BackupRestoreActivity.beginRestore()
  await finish('c1', 'updated', 'interrupted')
  await finish('b1')
  await finish('d1')
  await finish('e1')
  await rejection
  assert.equal(persisted.length, 1)
  assert.deepEqual(live.get('c1').chapters.map(chapter => chapter.id), ['existing'])
  backup.BackupRestoreActivity.finishRestore()

  const stale = update.checkLibraryUpdates(new Set(['c1']))
  const staleResult = assert.rejects(stale, /library_update_restore_interrupted/)
  backup.BackupRestoreActivity.beginRestore()
  backup.BackupRestoreActivity.finishRestore()
  await finish('c1', 'updated', 'pre-restore')
  await staleResult
  assert.deepEqual(live.get('c1').chapters.map(chapter => chapter.id), ['existing'])

  started.length = 0
  const scoped = update.checkLibraryUpdates(new Set(['a2', 'c1', 'removed']))
  assert.deepEqual(started, ['a2', 'c1'])
  await finish('a2')
  await finish('c1')
  assert.deepEqual((await scoped).results.map(result => result.comicId), ['a2', 'c1'])
  assert.equal((await update.checkLibraryUpdates(new Set())).totalCount, 0)
})

test('downloading a new Suwayomi chapter before a shelf check preserves its update and the old phone copy', async () => {
  const update = makeCheck()
  const serverId = 'suwayomi-local'
  const manga = { id: 7, title: 'Book' }
  const chapter = id => ({ id, mangaId: 7, sourceOrder: id, pageCount: 4, name: 'Chapter ' + id })
  const key = id => server.suwayomiChapterId(serverId, id)
  let remote = { manga, chapters: [chapter(11)] }
  let live = server.suwayomiComic(serverId, remote)
  live.personalNotes = 'Keep this'
  update.libraryStore = { listComicSummaries: () => [live], getComic: () => live, getComicSummary: () => live,
    upsertComic: comic => { live = comic } }
  update.remoteServerStore = { suwayomiClient: async () => ({ serverId, details: async () => remote }) }
  remote = { manga, chapters: [chapter(11), chapter(12), chapter(13)] }
  live = server.suwayomiShelfForDownload(live, server.suwayomiComic(serverId, remote, live), [key(12)])
  assert.deepEqual(live.chapters.map(row => row.id), [key(11), key(12)])
  const checked = (await update.checkLibraryUpdates()).results[0]
  assert.deepEqual(checked.addedChapterIds, [key(12), key(13)])
  assert.equal((await update.checkLibraryUpdates()).results[0].status, 'unchanged')
  remote = { manga, chapters: [chapter(13), chapter(11)] }
  assert.equal((await update.checkLibraryUpdates()).results[0].addedChapterIds, undefined)
  const detail = server.suwayomiComic(serverId, remote, live)
  server.retainSuwayomiChapters(detail, live, () => new Set([key(12)]))
  assert.ok(detail.chapters.some(row => row.id === key(12)))
  assert.equal(live.personalNotes, 'Keep this')

  // A successful refresh can remove even the last chapter. The phone still
  // owns the historical identities, but they are no longer server releases.
  const previous = live.chapters.map(row => row.id)
  remote = { manga, chapters: [] }
  const emptied = (await update.checkLibraryUpdates()).results[0]
  assert.equal(emptied.status, 'unchanged')
  assert.equal(emptied.newChapterCount, 0)
  assert.deepEqual(live.sourceMetadata.sharedChapterIds, [])
  assert.deepEqual(live.chapters.map(row => row.id), previous)
  assert.equal(live.personalNotes, 'Keep this')
  assert.deepEqual(server.suwayomiSavedCatalogue(live, () => new Set([key(12)])).chapters.map(row => row.id), [key(12)])
  assert.deepEqual(live.chapters.map(row => row.id), previous)
  remote = { manga, chapters: [chapter(13)] }
  assert.deepEqual((await update.checkLibraryUpdates()).results[0].addedChapterIds, [key(13)])
})

test('library checks reuse fresh chapter context and only skip a confirmed recent status', async () => {
  const owner = serviceFile.statements.find(node => node.name?.text === 'LibraryUpdateService')
  const methods = owner.members.filter(node => [
    'checkSourceRuntimeComic', 'fetchSourceRuntimeDetail', 'fetchSourceRuntimeChapters', 'skippedResult',
  ].includes(node.name?.text))
  const helpers = serviceFile.statements.filter(node => ts.isVariableStatement(node) || [
    'sourceMangaIdFromComic', 'sourceKeyForComic', 'safeLibraryUpdateSourceKey', 'providerKindForComic',
  ].includes(node.name?.text))
  const events = []
  let date = 1_000
  let revision = '0'
  let detailFails = false
  const entry = { sourceId: 'fixture', enabled: true }
  const context = { owner: 'work' }
  const comic = { id: 'fixture:work', sourceRuntimeId: 'fixture', sourcePath: 'https://fixture.invalid/work',
    sourceMetadata: { status: 'ongoing' } }
  const { UpdateCheck } = compile(`
    const { AppStrings, Date, DiagnosticLogger, MangaStatus, appSourceSettingsStore, sourceRuntimeEntryEnabled,
      fetchSourceMangaDetail, resolveSourceChapterList, safeLibraryUpdateFailureCode } = require('fixture')
    ${helpers.map(node => node.getText(serviceFile)).join('\n')}
    export class UpdateCheck { ${methods.map(node => node.getText(serviceFile)).join('\n')} }
  `, { fixture: { ...strings, ...report, Date: { now: () => date }, DiagnosticLogger: { debug() {} },
    MangaStatus: { UNKNOWN: 'unknown' }, sourceRuntimeEntryEnabled: source => source.enabled,
    appSourceSettingsStore: { revisionForSource: () => revision, loadForSource: () => ({}) },
    fetchSourceMangaDetail: async () => {
      events.push('detail')
      if (detailFails) throw Error('network')
      return { detail: { status: 'ongoing' }, chapterContext: context }
    },
    resolveSourceChapterList: async (_source, _id, _url, isCurrent, chapterContext) => {
      assert.equal(isCurrent(), true)
      events.push(chapterContext === context ? 'chapters with context' : 'chapters without context')
      return { resolved: true, chapters: [] }
    },
  } })
  const update = new UpdateCheck()
  update.sourceRegistry = { lookup: () => ({ ok: true, entry }) }
  update.libraryStore = { getComic: () => undefined }
  const check = async (expected) => {
    assert.equal((await update.checkSourceRuntimeComic(comic, 1)).status, 'skipped')
    assert.deepEqual(events.splice(0), expected)
  }
  await check(['detail', 'chapters with context'])
  await check(['chapters without context'])
  update.refreshWorkInfo = true
  await check(['detail', 'chapters with context'])
  update.refreshWorkInfo = false
  date += 5 * 60 * 1000
  await check(['detail', 'chapters with context'])
  revision = '1'
  detailFails = true
  await check(['detail', 'chapters without context'])
  detailFails = false
  await check(['detail', 'chapters with context'])
})
