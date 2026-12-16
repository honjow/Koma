const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const test = require('node:test')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ??
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

test('both device lock contention codes yield to the live owner while unrelated IO failures propagate', () => {
  let code = 13900010
  let closed = 0
  const fileIo = {
    OpenMode: { CREATE: 1, READ_WRITE: 2 },
    openSync: () => ({ tryLock() { throw Object.assign(new Error('lock'), { code }) } }),
    closeSync: () => { closed++ },
  }
  const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/model/ArchiveMigrationOwnership.ets'), 'utf8')
  const { outputText } = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  })
  const exports = {}
  new Function('require', 'exports', outputText)(() => ({ fileIo }), exports)
  assert.equal(exports.archiveMigrationHasLiveOwner('/fixture'), true)
  code = 13900034
  assert.equal(exports.archiveMigrationHasLiveOwner('/fixture'), true)
  code = 13900012
  assert.throws(() => exports.archiveMigrationHasLiveOwner('/fixture'), { code })
  assert.equal(closed, 3)
})

test('background migration stages under a live owner and resumes durable work after a time slice', async () => {
  const filesDir = '/fixture/files'
  const root = '/fixture/downloads'
  const context = { filesDir, cacheDir: '/fixture/cache' }
  // An older pending job may include an obsolete path. Its only durable
  // settings are the generation and format. Work belongs to system DOWNLOAD.
  const payload = JSON.stringify({ generation: 7, convertLoose: true })
  const previous = JSON.stringify({ root: '/unrelated', convertLoose: true, generation: 7 })
  const files = new Map([[`${filesDir}/plan`, previous]])
  const pending = new Set(['one', 'two'])
  const prepared = []
  const writes = []
  const closed = []
  let uiOwnsStorage = true
  let time = 0
  let currentGeneration = 7
  const ports = {
    '@kit.AbilityKit': { appManager: { getRunningProcessInformation: async () => [] } },
    '@kit.CoreFileKit': { fileIo: {
      accessSync: name => files.has(name), access: async () => false,
      readTextSync: name => files.get(name), closeSync: token => closed.push(token),
    } },
    '../common/Constants': {},
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { info() {}, exception: (_domain, _event, error) => { throw error } } },
    '../import/LegacyZipImportMigration': { LegacyZipImportMigration: class {
      async run(_context, idle, _publish, _root, stage) {
        assert.ok(idle())
        assert.equal(stage !== undefined, uiOwnsStorage)
        return stage === undefined
      }
    } },
    '../import/LocalImportCommitService': { LocalImportCommitService: class {} },
    './ArchiveMigrationOwnership': {
      archiveMigrationHasLiveOwner: () => uiOwnsStorage,
      tryArchiveMigrationWriter: () => uiOwnsStorage ? undefined : 'writer',
      tryArchivePreparation: () => 'preparation',
    },
    './AppFileTextPersistence': { writeAppTextFile: (name, value) => files.set(name, value) },
    './AutomationStateEpoch': { currentAutomationEpoch: (_context, generation) => generation === currentGeneration },
    './BackgroundMaintenanceContract': { ARCHIVE_MIGRATION_DONE: 'done', ARCHIVE_MIGRATION_PLAN: 'plan' },
    './KomaContentStorage': { komaContentStorageBase: () => root },
    './LibraryPersistence': {
      AppFilesLibraryStorePersistenceAdapter: class {}, LibraryStorePersistenceService: class { restoreForLaunch() {} },
      prepareLiveLibraryStorage: async () => {},
    },
    './LibraryStore': { InMemoryLibraryStore: class {} },
    './OfflineDownloadCbz': {
      listFlatCbzMigrationWork: async directory => {
        assert.equal(directory, root)
        return pending.size === 0 ? [] : [{ comicId: 'work', chapterIds: [...pending] }]
      },
      prepareBackgroundDownloadCbz: async (_store, _work, chapter) => prepared.push(chapter),
      migrateDownloadedChapterToFlatCbz: async (_store, _work, chapter) => {
        pending.delete(chapter)
        writes.push(chapter)
        if (chapter === 'one') time += 105001
      },
    },
    './OfflineDownloadStore': { createOfflineDownloadStableHash: () => 'root', OfflineDownloadStore: class {} },
  }
  const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/model/BackgroundArchiveMigrationWorker.ets'), 'utf8')
  const { outputText } = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  })
  const exports = {}
  new Function('require', 'exports', 'Date', outputText)(name => {
    assert.ok(Object.hasOwn(ports, name), name)
    return ports[name]
  }, exports, { now: () => time })
  const run = () => exports.runBackgroundArchiveMigration(context, () => false)

  assert.equal(await run(), false)
  assert.deepEqual(prepared, ['one', 'two'])
  assert.deepEqual(writes, [])
  assert.deepEqual(closed, ['preparation'])
  uiOwnsStorage = false
  assert.equal(await run(), false)
  assert.deepEqual(writes, ['one'])
  assert.equal(files.has(`${filesDir}/done`), false)
  currentGeneration = 8
  assert.equal(await run(), false)
  assert.deepEqual(writes, ['one'])
  currentGeneration = 7
  assert.equal(await run(), true)
  assert.deepEqual(writes, ['one', 'two'])
  assert.equal(files.get(`${filesDir}/done`), payload)
  assert.equal(await run(), true)
  assert.deepEqual(closed, ['preparation', 'writer', 'writer'])
})
