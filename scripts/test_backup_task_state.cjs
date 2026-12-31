const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { resolve } = require('node:path')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const read = path => readFileSync(resolve(__dirname, '../entry/src/main/ets', path), 'utf8')

function evaluate(source, globals) {
  const js = ts.transpileModule(source, { compilerOptions: {
    target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS,
  } }).outputText
  const exports = {}
  new Function('exports', ...Object.keys(globals), js)(exports, ...Object.values(globals))
  return exports
}

const source = read('pages/BackupManagementPage.ets')
const firstBuilder = source.indexOf('  @Builder')
const restoreLogicStart = source.indexOf('  private async closeBackupLoading(): Promise<void> {')
const restoreLogicEnd = source.indexOf('  @Builder\n  private BackupActions()', restoreLogicStart)
if (firstBuilder < 0 || restoreLogicStart < 0 || restoreLogicEnd < 0) {
  throw new Error('BackupManagementPage import logic boundaries were not found')
}
// Restore state logic lives after the ArkUI builders. Include its real methods in this
// state harness instead of silently testing a class excerpt without that behavior.
const pageLogic = (source.slice(0, firstBuilder) + source.slice(restoreLogicStart, restoreLogicEnd) + '\n}')
  .replace(/^import[\s\S]*?from '[^']+'\n/gm, '').replace('@ComponentV2', '')
  .replace(/@(Local|Param|Event) /g, '').replace(/@(Monitor|Provider)\('[^']+'\)/g, '')
  .replace('export struct', 'export class')
const { DiagnosticsRedactor } = evaluate(read('diagnostics/DiagnosticsRedactor.ets'), {})
const { BackupRestoreActivity } = evaluate(read('model/BackupRestoreActivity.ets'), {})
let mihonImportError
let finishMihonImport
const { BackupManagementPage } = evaluate(pageLogic, {
  ...evaluate(read('model/BackupSelection.ets'), {}),
  ...evaluate(read('state/ScrollInputFocus.ets'), {}),
  Scroller: class {}, connectLayoutSafeArea: () => ({}),
  BackupManagementState: class {}, InMemoryLibraryStore: class {},
  DEFAULT_BACKUP_AUTOMATIC_PREFERENCES: { enabled: false },
  DEFAULT_BACKUP_CONTENT_PREFERENCES: {}, AppStrings: { get: key => key,
    format: (key, ...args) => key === 'backup_failure_diagnostics' ? args[0] : key },
  connectLanguageState: () => ({}),
  connectAppForegroundState: () => ({ active: false }),
  DiagnosticLogger: { error() {}, warn() {}, exception() {}, errorSummary: DiagnosticsRedactor.errorSummary },
  MihonImportService: class {
    async importBackup(_bytes, current, observe) {
      assert.equal(await BackupRestoreActivity.beginRestoreWhenIdle(current, observe), true)
      try {
        await new Promise(resolve => { finishMihonImport = resolve })
        throw mihonImportError
      } finally {
        BackupRestoreActivity.finishRestore()
      }
    }
  },
  synchronizeBackgroundMaintenance: async () => {},
  listCloudBackups: async () => [],
  appMembership: { hasProAccess: () => true },
  BACKUP_PASSPHRASE_MIN_LENGTH: 8, BACKUP_DECRYPT_FAILURE_CODE: 'backup_decrypt_failed',
  BACKUP_ENVELOPE_FAILURE_CODE: 'backup_invalid_encrypted_envelope',
  komaAlertOptions: options => options, komaPromptDialogOptions: options => options,
  komaCustomDialogOptions: options => options, komaLoadingDialogOptions: options => options, DialogAlignment: { Center: 0 },
  backupUnencryptedExportWarning: () => "Unencrypted export",
  $r: key => key,
  console: { info() {} },
})
const drain = async () => { for (let i = 0; i < 30; i++) await Promise.resolve() }

async function backupEncodingReleasesAfterCapture() {
  const file = read('model/BackupService.ets')
  const parsed = ts.createSourceFile('BackupService.ts', file, ts.ScriptTarget.Latest, true)
  const cls = parsed.statements.find(node => node.name?.text === 'BackupService')
  const members = cls.members.filter(member => ['encodeNewBackup', 'exportFromSnapshot'].includes(member.name?.text))
  let worker, encoded
  const { Backup } = evaluate(`export class Backup { ${members.map(member => member.getText(parsed)).join('\n')} }`, {
    needsSuwayomiIdentities: evaluate(read('model/BackupSelection.ets'), {}).needsSuwayomiIdentities,
    BackupRestoreActivity, BACKUP_SCHEMA_VERSION: 1, BACKUP_ENCRYPTED_SCHEMA_VERSION: 2,
    exportBackupSensitiveData: async () => ({}), formatBackupExportedAt: String,
    exportBackupTask: () => {}, komaContentStorageBase: () => '/fixture',
    taskpool: { Priority: {}, Task: class {
      onReceiveData(receive) { this.receive = receive }
    }, execute(task) { worker = task; return new Promise(resolve => { encoded = resolve }) } },
  })
  const owner = new Backup()
  owner.buildBackupMetadata = async () => ({ exportedAt: 12 })
  const started = owner.encodeNewBackup(undefined, 'fixture')
  await drain()
  assert.throws(() => BackupRestoreActivity.beginRestore(), /backup_restore_busy/)
  worker.receive('snapshot_ready')
  await drain()
  BackupRestoreActivity.beginRestore()
  try {
    encoded(new ArrayBuffer(3))
    assert.deepEqual((await started).preview, { exportedAt: 12, exportedAtText: '12', encrypted: true })
  } finally {
    BackupRestoreActivity.finishRestore()
  }
}

function fixture() {
  const calls = [], page = new BackupManagementPage(), dialogs = []
  let nextDialogId = 0
  let savedAutomaticPreferences = { enabled: true }
  const ui = { get dialog() { return dialogs.at(-1)?.options } }
  const service = {
    refreshLocalBackupList: async () => {},
    loadAutomaticPreferences: async () => ({ ...savedAutomaticPreferences }),
    automaticEncryptionConfigured: async () => false,
    saveAutomaticEncryption: async passphrase => { calls.push(['automatic encryption', passphrase]) },
    saveAutomaticPreferences: async patch => {
      calls.push(patch)
      savedAutomaticPreferences = { ...savedAutomaticPreferences, ...patch }
      return savedAutomaticPreferences
    },
    loadContentPreferences: async () => ({}),
    exportLocal: async () => { calls.push('local') },
    exportEncryptedLocal: async passphrase => { calls.push(['encrypted local', passphrase]) },
    exportToPicker: async (_content, observe) => {
      assert.equal(ui.dialog.autoCancel, false)
      await observe('picker')
      assert.equal(ui.dialog, undefined)
      calls.push('new file')
      return undefined
    },
    exportEncryptedToPicker: async (passphrase, _content, observe) => {
      await observe('picker')
      calls.push(['encrypted new file', passphrase])
      return undefined
    },
    exportLocalCopyToPicker: async (fileName, passphrase, observe) => {
      await observe('picker')
      assert.equal(ui.dialog, undefined)
      calls.push([fileName, passphrase])
      return undefined
    },
    selectImportPreviewFromPicker: async () => undefined,
    selectLocalBackup: async fileName => {
      calls.push(fileName)
      return { payload: 'encrypted fixture', preview: { encrypted: true, decrypted: false } }
    },
    decryptPreview: async () => ({ payload: 'decrypted fixture', preview: { encrypted: true, decrypted: true } }),
    importDecrypted: async payload => {
      calls.push(['restore decrypted', payload])
      return { refreshFailed: false, cleanupFailed: false }
    },
  }
  page.active = true
  page.context = () => ({})
  page.getUIContext = () => ({
    getPromptAction: () => ({
      openCustomDialog: async options => {
        if (ui.dialog !== undefined) {
          assert.equal(page.backupDialog, 'restore', 'only a restore preview stays behind loading')
          assert.equal(options.autoCancel, false)
        }
        const id = ++nextDialogId
        dialogs.push({ id, options })
        if (options.autoCancel !== false) options.onDidAppear?.()
        return id
      },
      closeCustomDialog: id => {
        const opened = dialogs.pop()
        assert.equal(opened.id, id)
        opened.options.onDidDisappear()
      },
    }),
    showAlertDialog: options => { ui.alert = options },
  })
  page.backupService = () => service
  page.showToast = message => calls.push(message)
  page.showInfoDialog = title => calls.push(title)
  return { page, service, calls, ui }
}

async function run() {
  const { page, service, calls, ui } = fixture()
  const editor = fixture().page
  editor.exportCustomCovers()
  await drain()
  editor.encryptBackup = true
  editor.exportPassphrase = 'fixture secret'
  await editor.editScope('save')
  editor.toggleScopeKey('notes')
  editor.finishScope() // dismiss without confirmation
  await drain()
  assert.deepEqual(editor.draftParts, ['covers'])
  assert.equal(editor.exportPassphrase, 'fixture secret')
  assert.equal(editor.saveToFile, true)
  await editor.editScope('save')
  editor.toggleScopeKey('notes')
  editor.confirmScope()
  editor.finishScope()
  await drain()
  assert.deepEqual(editor.draftParts, ['covers', 'notes'])
  await editor.closeBackupDialog()
  assert.equal(editor.exportPassphrase, '')
  const paint = async () => {
    await drain()
    assert.equal(ui.dialog.autoCancel, false)
    ui.dialog.onDidAppear()
    await drain()
  }
  // The reported regression was the native switch sending the hydrated value
  // on mount. A real edit should persist once, even before the first write settles.
  assert.equal(page.automaticPreferencesState, 'loading')
  page.setAutomaticBackupEnabled(true)
  page.onRefreshRevision(); await drain()
  assert.equal(page.autoPreferences.enabled, true)
  page.setAutomaticBackupEnabled(true)
  assert.deepEqual(calls, [])
  page.setAutomaticBackupEnabled(false)
  page.setAutomaticBackupEnabled(false)
  await drain()
  assert.deepEqual(calls.splice(0), [{ enabled: false }, 'backup_auto_saved_toast'])

  page.setAutomaticBackupEnabled(true)
  page.setAutomaticBackupInterval(24)
  await drain()
  assert.deepEqual(calls.splice(0), [{ enabled: true }, { intervalHours: 24 }, 'backup_auto_saved_toast'])
  assert.deepEqual(page.autoPreferences, { enabled: true, intervalHours: 24 })

  page.openSaveDialog()
  page.submitBackupSave()
  page.submitBackupSave()
  await drain()
  assert.equal(ui.dialog.autoCancel, false)
  assert.deepEqual(calls, [], 'creation waits until the loading dialog is visible')
  ui.dialog.onDidAppear()
  await drain()
  assert.equal(ui.dialog, undefined)
  assert.deepEqual(calls.splice(0), ['local', 'backup_local_saved_toast'])

  page.openSaveDialog()
  page.encryptBackup = true
  page.exportPassphrase = 'secure test value'
  page.exportPassphraseConfirm = 'different value'
  page.submitBackupSave()
  assert.equal(page.passphraseError, 'backup_passphrase_mismatch')
  assert.deepEqual(calls, [])
  page.exportPassphraseConfirm = page.exportPassphrase
  page.submitBackupSave(); await drain()
  ui.dialog.onDidAppear()
  await drain()
  assert.deepEqual(calls.splice(0), [['encrypted local', 'secure test value'], 'backup_local_saved_toast'])
  assert.equal(page.backupDialogShown, false)

  const exportEncryptedLocal = service.exportEncryptedLocal
  service.exportEncryptedLocal = async () => { throw new Error('backup_content_invalid') }
  page.openSaveDialog()
  page.encryptBackup = true
  page.exportPassphrase = page.exportPassphraseConfirm = 'secure test value'
  page.submitBackupSave(); await drain()
  ui.dialog.onDidAppear()
  await drain()
  assert.equal(page.busy, false)
  assert.equal(ui.dialog.autoCancel, true, 'a failed save returns to the form after dismissing loading')
  assert.equal(page.exportPassphraseConfirm, 'secure test value')
  assert.deepEqual(calls.splice(0), ['backup_dialog_create_failed_title'])
  page.closeBackupDialog()
  service.exportEncryptedLocal = exportEncryptedLocal

  const titleOnly = page.showInfoDialog
  page.showInfoDialog = (title, message) => calls.push([title, message])
  // On 197, saving inside Koma failed on the directory check (13900012) or
  // the write itself (13900001). Only a file export has a location to reselect.
  for (const error of [Object.assign(new Error('Permission denied'), { code: 13900012 }),
    Object.assign(new Error('Operation not permitted'), { code: 13900001 }),
    new Error('backup_local_directory_not_writable')]) {
    page.showBackupFailure('backup_dialog_create_failed_title', 'backup_export_local_failed_message',
      'local_export_failed', error)
    assert.deepEqual(calls.splice(0), [['backup_dialog_create_failed_title', 'backup_local_directory_not_writable']])
  }
  page.showBackupFailure('backup_dialog_export_failed_title', 'backup_export_file_failed_message',
    'file_export_failed', Object.assign(new Error('Operation not permitted'), { code: 13900001 }))
  assert.deepEqual(calls.splice(0), [['backup_dialog_export_failed_title', 'backup_export_access_denied_message']])
  page.showInfoDialog = titleOnly

  page.openSaveDialog()
  page.saveToFile = true
  page.submitBackupSave()
  await drain()
  ui.dialog.onDidAppear()
  await drain()
  assert.deepEqual(calls.splice(0), ['new file'], 'direct export does not generate a local record')
  assert.equal(page.backupDialogShown, true)
  page.encryptBackup = true
  page.exportPassphrase = page.exportPassphraseConfirm = 'secure test value'
  page.submitBackupSave(); await drain()
  ui.dialog.onDidAppear()
  await drain()
  assert.deepEqual(calls.splice(0), [['encrypted new file', 'secure test value']])
  page.closeBackupDialog()

  page.openSaveDialog('chosen.json')
  page.encryptBackup = true
  page.exportPassphrase = page.exportPassphraseConfirm = 'secure test value'
  page.submitBackupSave(); await drain()
  await paint()
  assert.deepEqual(calls.splice(0), [['chosen.json', 'secure test value']])
  assert.equal(page.backupDialogShown, true, 'canceling the save picker leaves the dialog available')
  page.closeBackupDialog()
  assert.equal(page.exportPassphrase, '')

  page.importBackup(); await drain()
  assert.equal(page.backupDialogShown, false, 'canceling the picker never opens a blank restore view')
  page.selectLocalBackup({ fileName: 'local.koma-backup', displayName: 'Local', preview: { exportedAt: 1 } }); await drain()
  assert.deepEqual(calls, [], 'reading starts only after the local feedback can be seen')
  assert.equal(page.backupLoadingContent, 'app.string.backup_reading_file')
  await paint()
  assert.equal(page.backupDialog, 'restore')
  assert.equal(page.selectedBackupName, 'Local')
  assert.equal(page.selectedBackupPayload, '', 'encrypted data cannot be restored before decryption')
  page.importPassphrase = 'secure test value'
  page.decryptSelectedBackup(); await drain()
  assert.equal(page.backupLoadingContent, 'app.string.backup_decrypting_file')
  await paint()
  assert.equal(page.selectedBackupPreview.decrypted, true)
  assert.deepEqual(calls.splice(0), ['local.koma-backup'])
  let finishCurrentWrite, finishRestore
  const pendingWrite = BackupRestoreActivity.runWrite(() => new Promise(resolve => { finishCurrentWrite = resolve }))
  const importDecrypted = service.importDecrypted
  service.importDecrypted = async (payload, current, observe) => {
    assert.equal(await BackupRestoreActivity.beginRestoreWhenIdle(current, observe), true)
    try {
      await new Promise(resolve => { finishRestore = resolve })
      return await importDecrypted(payload)
    } finally {
      BackupRestoreActivity.finishRestore()
      service.importDecrypted = importDecrypted
    }
  }
  page.runRestoreSelectedBackup(); await drain()
  await paint()
  assert.equal(page.restoreConfirmLabel(), 'backup_waiting_for_writes')
  assert.equal(page.backupLoadingContent, 'app.string.backup_waiting_for_writes')
  finishCurrentWrite(); await pendingWrite; await drain()
  assert.equal(page.restoreConfirmLabel(), 'backup_restore_in_progress')
  assert.equal(page.backupLoadingContent, 'app.string.backup_restore_in_progress')
  finishRestore(); await drain()
  assert.deepEqual(calls.splice(0), [['restore decrypted', 'decrypted fixture'], 'backup_dialog_imported_title'])
  assert.equal(page.backupDialogShown, false)
  assert.equal(page.selectedBackupPayload, '')

  page.selectLocalBackup({ fileName: 'local.koma-backup', displayName: 'Local', preview: { exportedAt: 1 } })
  await paint()
  page.importPassphrase = 'secure test value'
  page.decryptSelectedBackup()
  await paint()
  calls.splice(0)
  page.onRestoreCompleted = () => { throw Error('read library after commit') }
  page.showInfoDialog = (title, message) => calls.push([title, message])
  page.runRestoreSelectedBackup()
  await paint()
  assert.deepEqual(calls.splice(0), [['restore decrypted', 'decrypted fixture'],
    ['backup_dialog_imported_title', 'backup_imported_refresh_failed']])
  assert.equal(page.backupDialogShown, false)

  page.openRestorePreview({ payload: 'confirmed backup', preview: { encrypted: false } }, '')
  await drain()
  service.import = async (_payload, isCurrent) => {
    assert.equal(isCurrent(), true)
    throw Error('backup_recovery_pending')
  }
  page.runRestoreSelectedBackup()
  await paint()
  assert.deepEqual(calls.splice(0), [['backup_restore_failed_title', 'backup_restore_recovery_needed']])
  assert.equal(page.selectedBackupPayload, 'confirmed backup')
  await page.closeBackupDialog()

  page.selectedMihonBackup = { bytes: new ArrayBuffer(1) }
  page.openBackupDialog('restore')
  await drain()
  mihonImportError = Object.assign(Error('data at /data/storage/private/application token=secret'), { code: 14800021 })
  page.runMihonImport()
  await paint()
  assert.equal(page.restoreConfirmLabel(), 'backup_import_in_progress')
  finishMihonImport(); await drain()
  const [[title, message]] = calls.splice(0)
  assert.equal(title, 'backup_dialog_import_failed_title')
  assert.match(message, /backup_mihon_import_failed_message/)
  assert.match(message, /14800021/)
  assert.doesNotMatch(message, /private\/application|token=secret|mihon_import_failed\b/)
  assert.equal(page.backupDialogShown, true)
  assert.equal(page.restoreConfirmLabel(), 'mihon_import_confirm')
  await page.closeBackupDialog()

  const saved = []
  const backupSource = read('model/BackupService.ets')
  const copy = backupSource.slice(backupSource.indexOf('  async exportLocalCopyToPicker('),
    backupSource.indexOf('  private async saveBackupToPicker('))
  const decode = backupSource.slice(backupSource.indexOf('  private async decodeBackupSelection('),
    backupSource.indexOf('  private async previewDecrypted('))
  let original = 'earlier snapshot'
  let encrypted = false
  const { CopyService } = evaluate('export class CopyService { ' + decode + copy + ' }', {
    BACKUP_FILE_EXTENSION: '.komabk',
    ensureLocalBackupDirectory: async () => {},
    backupFileExtension: name => name.endsWith('.json') ? '.json' : '.koma-backup',
    readBackupBytes: async name => { saved.push(name); return original },
    isIndexedBackupFile: () => false,
    readBackupFileHeader: () => undefined,
    decodeBackupFile: async bytes => bytes,
    BackupEncryptionService: class { async encryptFile(payload, password) { return { bytes: [payload, password] } } },
  })
  const copyService = new CopyService()
  copyService.requireLocalBackupFileName = name => name
  copyService.localBackupPath = name => name
  copyService.preview = () => ({ encrypted })
  copyService.saveBackupToPicker = async (bytes, fileName, isEncrypted, observe) => {
    assert.equal(observe, undefined)
    saved.push([bytes, fileName, isEncrypted])
    return 'saved'
  }
  assert.equal(await copyService.exportLocalCopyToPicker('earlier.json', 'test secret'), 'saved')
  assert.deepEqual(saved, ['earlier.json', [['earlier snapshot', 'test secret'], 'earlier.komabk', true]])
  original = 'existing envelope'
  encrypted = true
  await copyService.exportLocalCopyToPicker('renamed.json')
  assert.deepEqual(saved.at(-1), ['existing envelope', 'renamed.koma-backup', true])
  await assert.rejects(copyService.exportLocalCopyToPicker('renamed.json', 'test secret'), /backup_already_encrypted/)
}

async function testLocalListSnapshot() {
  const backupSource = read('model/BackupService.ets')
  const state = backupSource.slice(backupSource.indexOf('interface CachedLocalBackupFile'),
    backupSource.indexOf('export interface BackupAutomaticPreferences'))
    .replace('@ObservedV2', '').replaceAll('@Trace ', '')
  const list = backupSource.slice(backupSource.indexOf('  managementState()'),
    backupSource.indexOf('  async renameLocalBackup('))
  const files = new Map()
  const reads = []
  let listing
  const { ListService } = evaluate(state + 'export class ListService { ' + list + ' }', {
    ensureDir() {},
    ensureLocalBackupDirectory: async context => context.filesDir,
    isLocalBackupFileName: name => name.endsWith('.json'),
    DiagnosticLogger: { error() {} },
    fs: {
      listFile: async () => listing ? listing() : [...files.keys()],
      stat: async path => files.get(path).stat,
      readText: async path => { reads.push(path); return files.get(path).payload },
    },
  })
  const open = (directory = 'backups') => {
    const service = new ListService()
    service.context = { filesDir: directory }
    service.localBackupsDir = () => directory
    service.localBackupPath = fileName => fileName
    service.previewBackupFile = async name => { reads.push(name); return JSON.parse(files.get(name).payload) }
    service.localBackupRecord = (fileName, sizeBytes, preview) => ({ fileName, sizeBytes, preview })
    return service
  }
  const fixtureFile = (ino, exportedAt) => ({
    stat: { ino, size: 100, mtimeNs: BigInt(exportedAt), ctimeNs: BigInt(exportedAt) },
    payload: JSON.stringify({ exportedAt, encrypted: false }),
  })

  const first = open()
  const snapshot = first.managementState()
  assert.equal(snapshot.records, undefined)
  await first.refreshLocalBackupList()
  assert.deepEqual(snapshot.records, [])
  files.set('older.json', fixtureFile(1n, 1))
  files.set('newer.json', fixtureFile(2n, 2))
  await first.refreshLocalBackupList()
  assert.deepEqual(snapshot.records.map(record => record.fileName), ['newer.json', 'older.json'])

  const reopened = open()
  const retained = snapshot.records
  assert.equal(reopened.managementState().records, retained)
  assert.equal(open('other').managementState().records, undefined)
  await reopened.refreshLocalBackupList()
  assert.equal(snapshot.records, retained)
  assert.deepEqual(reads, ['older.json', 'newer.json'])

  listing = async () => { throw new Error('cannot list') }
  await reopened.refreshLocalBackupList()
  assert.equal(snapshot.failed, true)
  assert.equal(snapshot.records, retained)

  let finishOldScan
  listing = () => new Promise(resolve => { finishOldScan = resolve })
  const olderScan = first.refreshLocalBackupList()
  await drain() // Wait for directory preparation and the deliberately suspended older scan.
  listing = undefined
  files.delete('newer.json')
  files.set('older.json', fixtureFile(3n, 3))
  await reopened.refreshLocalBackupList()
  finishOldScan(['newer.json'])
  await olderScan
  assert.deepEqual(snapshot.records.map(record => record.preview.exportedAt), [3])
  assert.deepEqual(reads, ['older.json', 'newer.json', 'older.json'])
  assert.equal(snapshot.failed, false)

  files.set('damaged.json', { ...fixtureFile(4n, 4), payload: '{' })
  await reopened.refreshLocalBackupList()
  assert.deepEqual(snapshot.records.map(record => record.preview.exportedAt), [3],
    'An unreadable file must not hide other backups in the public directory')
  assert.equal(snapshot.failed, true)
  files.delete('damaged.json')
  await reopened.refreshLocalBackupList()
  assert.equal(snapshot.failed, false)
}

run().then(testLocalListSnapshot).then(backupEncodingReleasesAfterCapture).then(() => console.log('Backup workflow state OK')).catch(error => {
  console.error(error); process.exitCode = 1
})
