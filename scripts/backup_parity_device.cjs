const assert = require('node:assert/strict')
const crypto = require('node:crypto')
const fs = require('node:fs')
const path = require('node:path')
const { settingsFixture } = require('./check_backup_settings.cjs')
const { openInventoryDatabase } = require('./backup_storage_inventory.cjs')
const { environment, mkdir } = require('./backup_roundtrip_fixture.cjs')
const { fileIoBytes, arkTS, backupDoc, indexedBackupFixture } = require('./backup_file_fixture.cjs')

const sha256 = bytes => crypto.createHash('sha256').update(bytes).digest('hex')

function platform(env) {
  const { ports, settings } = env
  Object.assign(ports['@kit.CoreFileKit'], {
    fileUri: { FileUri: class { constructor(uri) { this.path = new URL(uri).pathname } },
      getUriFromPath: p => 'file://' + p },
    fileIo: {
      ...ports['@kit.CoreFileKit'].fileIo, ...fileIoBytes, mkdir,
      openSync: (file, mode) => ({ fd: fs.openSync(file, mode) }), closeSync: file => fs.closeSync(file.fd),
      readSync: (fd, bytes) => fs.readSync(fd, Buffer.from(bytes)),
      statSync: value => typeof value === 'number' ? fs.fstatSync(value) : fs.statSync(value),
      listFileSync: fs.readdirSync, copyFile: fs.promises.copyFile, renameSync: fs.renameSync, unlinkSync: fs.unlinkSync,
      rmdirSync: folder => fs.rmSync(folder, { recursive: true }),
      mkdirSync: folder => fs.mkdirSync(folder, { recursive: true }),
    },
  })
  Object.assign(ports['@kit.ArkTS'].util, { Base64Helper: arkTS.util.Base64Helper,
    TextEncoder: Object.assign(arkTS.util.TextEncoder, { create: () => new arkTS.util.TextEncoder() }) })
  ports['@kit.ArkTS'].taskpool = {
    Task: class {
      constructor(worker, ...args) { this.worker = worker; this.args = args }
      onReceiveData() {}
      static sendData() {}
    }, Priority: { LOW: 0 },
    execute: async (task, ...args) => typeof task === 'function' ? task(...args) : task.worker(...task.args),
  }
  Object.assign(ports.BackupRestoreActivity.BackupRestoreActivity, {
    hasPendingRecovery: () => false, beginRestoreWhenIdle: async () => { settings.restoring = true; return true },
    finishRestore: () => { settings.restoring = false }, blockUntilRestart() {},
  })
  // Existing stores already hold this module reference. Attach the production
  // logger to it, replacing only the file and system log sinks.
  const logger = ports.DiagnosticLogger
  delete ports.DiagnosticLogger
  env.names.add('DiagnosticLogger')
  ports.DiagnosticsStore = { DiagnosticsStore: { append: row => env.logs.push(row) } }
  ports.DiagnosticsLogFileSink = { DiagnosticsLogFileSink: { append() {} } }
  Object.assign(logger, env.load('diagnostics/DiagnosticLogger'))
  env.jar.setLazyInitializeWebEngine = () => {}
  ports.SourceWebSessionStore.appSourceWebSessionStore.configure(env.context,
    ports.SourceRuntimeAppRegistry.appSourceRuntimeRegistry)
  Object.assign(ports["@kit.PerformanceAnalysisKit"].hiTraceMeter, { startTrace() {}, finishTrace() {} })
  ports['@kit.ImageKit'] = { image: { createImageSource: data => ({
    getImageInfo() { assert.equal(Buffer.from(data).toString('ascii', 0, 6), 'GIF89a') }, release() {},
  }) } }
  ports.AppDateTime = { appDateTime: String }
  ports.AppForegroundState = { connectAppForegroundState: () => ({ active: true }) }
  ports.AutomationStateEpoch = { beginAutomationRestore() {}, finishAutomationRestore() {}, resetGeneratedAutomationWork() {} }
  ports.BackupDocumentJson = backupDoc

  ports['@kit.AbilityKit'] = { ConfigurationConstant: { ColorMode: { COLOR_MODE_DARK: 0 } } }
  ports.MembershipService = { appMembership: { hasProAccess: () => true } }
  delete ports.OfflineDownloadQueueStore
  Object.assign(ports.KomaContentStorage, {
    ensureKomaContentStorageBase: async ctx => ctx.filesDir, komaContentStorageBase: ctx => ctx.filesDir,
  })
  const state = { dataRevision: 0, userRevision: 0 }
  ports.ImageRuleState = { connectImageRuleState: () => state }
  ports.ImagePluginManagement = { imagePluginRows: () => [] }
  env.names.add('LocalLibraryMetadataService')
}

function packagePorts(env) {
  const { ports, entry } = env
  ports.SourceIndexService = { SourceIndexService: class {
    async loadSavedUrl() { return (await ports.SourceSubscriptionStorage.loadSourceSubscriptionPreferences(env.context)).url ?? '' }
    invalidateForBackupRestore() {}
    async reloadAfterBackupRestore() {}
  } }
  ports.SourcePackageManagerCache = { appSourcePackageManagerCache: { invalidate() {} } }
  ports.SourceRuntimeRegistry = { sourceRuntimePackageIconPath: () => undefined, SourceRuntimeRegistry: {
    reloadFromMetadata: (_, metadata) => ({ ok: true, registry: {
      list: () => metadata.entries.map(row => ({ ...row, wasmBytes: entry.wasmBytes })),
    } }) } }
  ports.SourcePackageImporter = { SOURCE_PACKAGE_WASM_FILE: 'source.wasm', normalizeSourceOperationCapabilityTokens: v => v }
  ports.SourcePresentation = { normalizeSourcePresentation: v => v }
  env.persistPackage = () => ports.SourceRegistryDatabase.writeSourceRegistryMetadata(
    path.join(env.context.filesDir, ports.SourceRegistryDatabase.SOURCE_REGISTRY_PATH), { schemaVersion: 1, entries: [entry] })
  // Installation is offline. Consume only staged manifest/bytes, never
  // attributes from the source environment. A rollback reloads the old package.
  let previous
  Object.assign(ports.SourceRuntimeAppRegistry, {
    restoreInstalledSourcePackagesAfterBackup() {
      if (previous) {
        for (const key of Object.keys(entry)) delete entry[key]
        Object.assign(entry, previous)
        previous = undefined
      }
      return true
    },
    async prepareSourcePackagesFromBackup(_, inline, staged) {
      assert.equal(staged?.count ?? inline.length, 1)
      const item = staged ? await staged.read(0) : inline[0]
      assert.equal(item.sourceId, item.manifest.package.id)
      assert.equal(item.version, item.manifest.package.version)
      const bytes = Uint8Array.from(Buffer.from(item.wasmBase64, 'base64'))
      assert.equal(bytes.length, item.wasmByteCount)
      assert.equal(sha256(bytes), item.manifest.runtime.wasmSha256)
      previous = { ...entry }
      return { ok: true, plan: {
        async commit() {
          Object.assign(entry, { sourceId: item.sourceId, manifestVersion: item.version, wasmBytes: bytes,
            wasmByteCount: bytes.length, enabled: item.enabled, authentication: item.manifest.permissions.authentication,
            webSessionOrigins: item.manifest.permissions.webSessionOrigins })
          Object.assign(entry, { manifestId: item.manifest.package.id, manifestName: item.manifest.package.name,
            capabilities: item.manifest.operationCapabilities })
          env.persistPackage()
          return { ok: true }
        },
        matchesBackupPackage: (id, hash) => id === entry.sourceId && hash === sha256(entry.wasmBytes),
        discard() {},
      } }
    },
  })
}

async function device(root) {
  const settings = settingsFixture()
  const env = environment(fs.mkdtempSync(path.join(root, 'device-')), settings)
  const { ports, load, context, names } = env
  env.settings = settings
  env.origin = 'https://reader.example.invalid'
  env.entry.webSessionOrigins = [env.origin]
  context.cacheDir = path.join(context.filesDir, 'cache')
  fs.mkdirSync(context.cacheDir)
  platform(env)
  packagePorts(env)
  for (const name of (`BackupService BackupExportWorker BackupBusinessSnapshot BusinessBackupExport BackupPreviewAnalysis
    BackupRestoreAttachments BackupRestoreCheckpoint ComicCoverBackupExport ComicPersonalization SourcePackageBackupExport SourceLocalizedNames
    LibraryRdbStorage LibraryPersistence LibraryCategoryIdentity LibraryCoreRows LibraryRelations LibraryListRows LibraryMihonRows ShelfSharedRows
    ChapterReadStateStore ReaderSessionStore ReaderRdbStorage ReaderDataRows ReaderOutboxRows FootprintScope FootprintTimeline ComicModels
    ReaderPreferencesStore ReaderWebtoonSettings ReaderIndicatorSettings ImageBannerRules ReaderManualCrop ReaderModeState
    SourceSettingsStore SourceFilterPreferencesStore SourceSettingObservationStore SourceSettingObservations
    SourcePreferencePersistence SourceConfigurationDatabases SourceRegistryDatabase SourceRegistryRows SettingsFormFields
    OfflineDownloadQueueStore OfflineDownloadStore OfflineDownloadRuntime SourceTriStateFilters
    ImageRuleDatabase ImageRuleStore ImageRuleRows ImageRuleAssetWorker ImageRuleAssetFiles
    DeviceSyncSignals ReaderPreferenceColumns CoverEnhancementPreferences`).split(/\s+/)) names.add(name)
  env.db = await openInventoryDatabase(settings, context)
  const rules = load('model/ImageRuleDatabase')
  await rules.prepareImageRuleDatabase(context)
  await rules.writeImageRuleDatabaseSnapshot(context, undefined, true)
  env.images = load('model/ImageRuleStore').ImageRuleStore.forContext(context)
  await env.images.prepareStorage()
  const source = load('sourceRuntime/SourceConfigurationDatabases')
  await source.prepareSourceConfigurationDatabases(context, true)
  const queue = load('model/OfflineDownloadQueueStore')
  await queue.prepareOfflineQueueDatabase(context)
  env.queue = new queue.OfflineDownloadQueueStore(context.filesDir)
  env.queue.prepareDatabase()
  Object.assign(settings.ports['./OfflineDownloadQueueStore'], queue)
  const library = load('model/LibraryPersistence')
  const reading = load('model/ReaderSessionStore')
  await library.prepareLiveLibraryStorage(context, true)
  await reading.prepareLiveReaderStorage(context, true)
  reading.appReaderSessionStore = () => ({ flush: () => true, reload() {} })
  env.reader = new (load('model/ReaderPreferencesStore').ReaderPreferencesStore)(context)
  env.orders = load('model/ChapterOrderLocalStore').chapterOrderLocalStore
  env.orders.configure(context.filesDir)
  ports.BackupIndexedFile = indexedBackupFixture(undefined, undefined, backupDoc, load('model/BackupPreviewAnalysis'))
  env.service = new (load('model/BackupService').BackupService)(context)
  env.parts = ports.BackupSelection.contentForParts(ports.BackupSelection.BACKUP_PARTS)
  return env
}

module.exports = { device, sha256 }
