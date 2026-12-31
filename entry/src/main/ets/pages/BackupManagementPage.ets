import { dismissInputOnDrag, FormInputFocus } from '../state/ScrollInputFocus'
import { appDateTime } from '../i18n/AppDateTime'
import { KomaModalScaffold, komaModalSheetOptions } from '../components/KomaModalScaffold'
import { BACKUP_GROUPS, STANDARD_PARTS, backupParts, contentForParts } from '../model/BackupSelection'
import { AnimatorResult, SymbolGlyphModifier } from '@kit.ArkUI'
import { LIST_DISCLOSURE_MS, ListDisclosureContent } from '../components/ui/ListDisclosureContent'
import { LibraryGridFrame } from '../state/LibraryGridMotion'
import { connectLibraryCoverLayout } from '../state/LibraryCoverLayoutState'
import { appMotion } from '../state/AppMotion'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { synchronizeBackgroundMaintenance } from '../model/BackgroundMaintenance'
import { selectAutomaticBackupDirectory, AutomaticBackupDirectorySelection } from '../model/BackupAutomaticDirectory'
import { BackupCloudRecord, listCloudBackups } from '../model/BackupCloudStorage'
import { appMembership, MembershipService } from '../membership/MembershipService'
import { komaMenuOptions, komaToastOptions, komaModalCardSurface, komaPromptDialogOptions, komaCustomDialogOptions,
  komaLoadingDialogOptions, komaAlertOptions } from '../theme/KomaPopupOptions'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { CustomContentDialogV2, LengthMetrics, LoadingDialogV2 } from '@kit.ArkUI'
import { common } from '@kit.AbilityKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { KomaIconButton } from '../components/ui/KomaIconButton'
import { KomaFormTextField } from '../components/ui/KomaFormTextField'
import { KomaDialogActionRow } from '../components/ui/KomaTextInputDialog'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { GroupedListSection, ListDivider, SectionHeader } from '../components/ui/GroupedListSection'
import { AppStrings } from '../i18n/AppStrings'
import {
  BACKUP_ACCEPTED_SCHEMA_VERSIONS,
  BACKUP_AUTOMATIC_INTERVAL_HOUR_OPTIONS,
  BACKUP_AUTOMATIC_RETENTION_COUNT_OPTIONS,
  BACKUP_SCHEMA_VERSION,
  BackupAutomaticPreferences,
  BackupAutomaticRunResult,
  BackupContentPreferences,
  BackupImportPreview,
  BackupImportSelectionPreview,
  BackupFileSelection,
  BackupLocalFilePreview,
  BackupLocalFileRecord,
  BackupExportPhase,
  BackupManagementState,
  BackupRestoreCompletion,
  BackupRestorePayload,
  BackupService,
  BackupAutomaticPreferencesPatch,
  DEFAULT_BACKUP_AUTOMATIC_PREFERENCES,
  DEFAULT_BACKUP_CONTENT_PREFERENCES,
  backupAutomaticIntervalLabel,
  backupAutomaticLastFailureText,
  backupAutomaticLastRunText,
  backupAutomaticRetentionLabel,
  backupEncryptionPlanLabel,
  backupImportConflictPolicy,
  backupLocalFileDetailText,
  backupManagementStorageNote,
  backupUnencryptedExportWarning,
} from '../model/BackupService'
import { MihonImportResult, MihonImportService, MihonImportSelection } from '../model/MihonImportService'
import { BackupRestoreWriteObserver, BackupRestoreWritePhase } from '../model/BackupRestoreActivity'
import { InMemoryLibraryStore, LibraryStore } from '../model/LibraryStore'
import { MihonImportSummary } from '../model/MihonImportPlanning'
import { BACKUP_DECRYPT_FAILURE_CODE, BACKUP_ENVELOPE_FAILURE_CODE, BACKUP_PASSPHRASE_MIN_LENGTH } from '../model/BackupEncryptionService'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { AppForegroundState, connectAppForegroundState } from '../state/AppForegroundState'
import { ThemeConstants } from '../theme/ThemeConstants'

function t(name: string): string {
  return AppStrings.get(name)
}

function tf(name: string, ...args: Array<string | number>): string {
  return AppStrings.format(name, ...args)
}

interface BackupPreviewRowParams {
  label: string
  value: string
}

interface SelectedBackupPreviewParams {
  preview: BackupImportPreview
}

interface BackupSaveDraft {
  saveToFile: boolean
  encrypted: boolean
  passphrase: string
  confirmation: string
}

type BackupPreferenceLoadState = 'loading' | 'ready' | 'failed'
const BACKUP_DISCLOSURE_DURATION_MS: number = 200
const CLOUD_BACKUP_LIST_REFRESH_MS: number = 5000
const BACKUP_SECTIONS: string[] = ['backup-actions', 'device-sync', 'backup-files', 'backup-cloud', 'backup-automatic', 'backup-details']

@ComponentV2
export struct BackupManagementPage {
  private readonly saveFocus: FormInputFocus = new FormInputFocus()
  private readonly restoreFocus: FormInputFocus = new FormInputFocus()
  @Param searchTarget: string = ''
  @Event onOpenDeviceSync: () => void = () => {}
  @Param libraryStore: LibraryStore = new InMemoryLibraryStore()
  @Event onMihonImported: () => void = () => {}
  @Param backupScroller: Scroller = new Scroller()
  @Param inModal: boolean = false
  @Provider('koma.modal.groupedCards') private modalGroupedCards: boolean = false
  @Local private backupSafeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Param refreshRevision: number = 0
  @Event onRestoreCompleted: () => void = () => {}
  @Local private backupDialogShown: boolean = false
  private backupDialogId: number = -1
  private active: boolean = false
  private backupDialogRequest: number = 0
  private finishBackupDialogClose?: () => void = undefined
  private finishBackupLoading?: () => Promise<void> = undefined
  @Local private backupDialog: 'save' | 'restore' | 'automaticEncryption' = 'save'
  @Local private automaticEncryptionConfigured: boolean | undefined = undefined
  @Local private exportFileName: string = ''
  @Local private saveToFile: boolean = false
  @Local private encryptBackup: boolean = false
  @Local private passphraseError: string = ''
  @Local private selectedBackupName: string = ''
  @Local private showTechnicalDetails: boolean = false
  @Local private showAutomaticOptions: boolean = false
  @Local private showPreviewDetails: boolean = false
  @Local private busy: boolean = false
  @Local private backupLoadingContent: Resource = $r('app.string.backup_reading_file')
  @Local private restoreWritePhase: BackupRestoreWritePhase | undefined = undefined
  @Local private selectedBackupPayload: BackupRestorePayload = ''
  @Local private selectedEncryptedBackupPayload: BackupRestorePayload = ''
  @Local private selectedBackupPreview: BackupImportPreview | undefined = undefined
  @Local private selectedMihonBackup: MihonImportSelection | undefined = undefined
  @Local private backupState: BackupManagementState = new BackupManagementState()
  @Local private localFileActionMenuKey: string = ''
  @Local private autoPreferences: BackupAutomaticPreferences = DEFAULT_BACKUP_AUTOMATIC_PREFERENCES
  @Local private automaticPreferencesState: BackupPreferenceLoadState = 'loading'
  private automaticPreferencesEpoch: number = 0
  @Local private automaticPreferencesPending: number = 0
  private pendingAutomaticPatches: Map<string, BackupAutomaticPreferencesPatch> = new Map()
  @Local private draftParts: string[] = []
  @Local private restoreParts: string[] = []
  @Local private availableParts: string[] = []
  @Local private editingScope: string = ''
  @Local private scopeMenuShown: boolean = false
  @Local private scopeSheetShown: boolean = false
  @Local private scopeDraft: string[] = []
  @Local private expandedGroup: number = -1
  @Local private scopeProgress: number[] = []
  private scopeAnimator?: AnimatorResult
  private suspendForSelection: boolean = false
  private readonly scopeGroups: string[][] = [
    ['covers', 'enhanced'], BACKUP_GROUPS[0], BACKUP_GROUPS[1].filter((key: string): boolean => key !== 'covers' && key !== 'enhanced'),
    BACKUP_GROUPS[2], BACKUP_GROUPS[3], BACKUP_GROUPS[4]
  ]
  private readonly scopeTitles: string[] = ['art', 'group0', 'group1', 'group2', 'group3', 'group4']
  @Local private contentPreferences: BackupContentPreferences = DEFAULT_BACKUP_CONTENT_PREFERENCES
  @Local private contentPreferencesState: BackupPreferenceLoadState = 'loading'
  @Local private contentPreferencesSaving: boolean = false
  private contentPreferencesEpoch: number = 0
  @Local private editingLocalBackupFileName: string = ''
  @Local private membership: MembershipService = appMembership
  @Local private cloudBackups: BackupCloudRecord[] = []
  @Local private cloudBackupListState: BackupPreferenceLoadState = 'loading'
  private cloudBackupListEpoch: number = 0
  private cloudBackupListRefreshing: boolean = false
  private cloudBackupListTimer: number = -1
  @Local private appForegroundState: AppForegroundState = connectAppForegroundState()
  @Local private editingLocalBackupName: string = ''
  @Local private exportPassphrase: string = ''
  @Local private exportPassphraseConfirm: string = ''
  @Local private importPassphrase: string = ''
  @Local private languageState: LanguageState = connectLanguageState()

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  @Monitor('refreshRevision')
  private onRefreshRevision(): void {
    this.loadLocalBackups()
    this.loadCloudBackups()
    if (this.automaticPreferencesPending === 0) this.loadAutomaticPreferences()
    this.loadContentPreferences()
  }

  private backupService(): BackupService {
    return new BackupService(this.context())
  }

  private loadLocalBackups(): void {
    void this.backupService().refreshLocalBackupList()
  }

  @Monitor('appForegroundState.active')
  private updateCloudBackupListRefresh(): void {
    if (!this.active || !this.appForegroundState.active) {
      if (this.cloudBackupListTimer !== -1) {
        clearInterval(this.cloudBackupListTimer)
        this.cloudBackupListTimer = -1
      }
      return
    }
    if (this.cloudBackupListTimer !== -1) return
    // A remote backup can reach the system directory after this page has opened.
    // Refresh the visible list without starting a system sync or flashing a loading row.
    this.cloudBackupListTimer = setInterval(() => { this.loadCloudBackups(true) }, CLOUD_BACKUP_LIST_REFRESH_MS)
    this.loadCloudBackups(true)
  }

  private loadCloudBackups(silent: boolean = false): void {
    if (silent && this.cloudBackupListRefreshing) return
    const epoch = ++this.cloudBackupListEpoch
    this.cloudBackupListRefreshing = true
    if (!silent) this.cloudBackupListState = 'loading'
    void listCloudBackups(this.context()).then((records: BackupCloudRecord[]): void => {
      if (!this.active || epoch !== this.cloudBackupListEpoch) return
      if (records.length !== this.cloudBackups.length || records.some((record, index): boolean =>
        record.fileName !== this.cloudBackups[index].fileName || record.uploaded !== this.cloudBackups[index].uploaded)) {
        this.cloudBackups = records
      }
      this.cloudBackupListState = 'ready'
    }).catch((error: Error): void => {
      if (silent) return
      DiagnosticLogger.exception('backup_management_page', 'cloud_backup_list_failed', error)
      if (this.active && epoch === this.cloudBackupListEpoch) this.cloudBackupListState = 'failed'
    }).finally((): void => {
      if (epoch === this.cloudBackupListEpoch) this.cloudBackupListRefreshing = false
    })
  }

  private lastLocalBackupFileName(): string | undefined {
    const records = this.backupState.records
    return records?.[records.length - 1]?.fileName
  }

  private loadAutomaticPreferences(): void {
    if (this.automaticPreferencesState === 'failed') this.automaticPreferencesState = 'loading'
    const epoch = ++this.automaticPreferencesEpoch
    void this.backupService().automaticEncryptionConfigured().then((configured: boolean): void => {
      if (epoch === this.automaticPreferencesEpoch) this.automaticEncryptionConfigured = configured
    }).catch((): void => {
      if (epoch === this.automaticPreferencesEpoch) this.automaticEncryptionConfigured = undefined
    })
    void this.backupService().loadAutomaticPreferences()
      .then((preferencesValue: BackupAutomaticPreferences) => {
        if (epoch !== this.automaticPreferencesEpoch) return
        this.autoPreferences = preferencesValue
        this.automaticPreferencesState = 'ready'
      })
      .catch((_error: Error) => {
        DiagnosticLogger.error('backup_management_page', 'auto_preferences_load_failed', '[BackupManagement] step=auto_preferences_load_failed code=backup_auto_preferences_failed')
        if (epoch !== this.automaticPreferencesEpoch) return
        this.automaticPreferencesState = 'failed'
      })
  }

  private loadContentPreferences(): void {
    if (this.contentPreferencesSaving) return
    if (this.contentPreferencesState === 'failed') this.contentPreferencesState = 'loading'
    const epoch = ++this.contentPreferencesEpoch
    void this.backupService().loadContentPreferences()
      .then((preferencesValue: BackupContentPreferences) => {
        if (epoch !== this.contentPreferencesEpoch) return
        this.contentPreferences = preferencesValue
        this.contentPreferencesState = 'ready'
      })
      .catch((_error: Error) => {
        DiagnosticLogger.warn('backup_management_page', 'content_preferences_load_failed', '[BackupManagement] step=content_preferences_load_failed code=backup_content_preferences_failed')
        if (epoch === this.contentPreferencesEpoch) this.contentPreferencesState = 'failed'
      })
  }

  private acceptedSchemaText(): string {
    return BACKUP_ACCEPTED_SCHEMA_VERSIONS.map((version: number) => `v${version}`).join(' / ')
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: message }))
    } catch (_error) {
    }
  }

  private showInfoDialog(title: string, message: string): void {
    try {
      void this.getUIContext().getPromptAction().showDialog(komaPromptDialogOptions({
        title,
        message,
        buttons: [
          { text: t('common_confirm'), color: ThemeConstants.BRAND_PRIMARY },
        ],
      })).catch((): void => { DiagnosticLogger.warn('backup_management_page', 'dialog_open_failed', 'reason=unavailable') })
    } catch (_error) {
      DiagnosticLogger.warn('backup_management_page', 'dialog_open_failed', 'reason=unavailable')
    }
  }

  private showBackupFailure(title: string, fallback: string, stage: string, error: Error): void {
    const reason = error?.message ?? ''
    if (reason === 'backup_restore_cancelled') return
    DiagnosticLogger.exception('backup_management_page', stage, error)
    if (!this.active) return
    let explanation = ''
    const code = (error as BusinessError)?.code
    // Koma's local archive uses DOWNLOAD. Only a user-selected export has
    // another location to choose. A failed write does not establish why.
    const accessDenied = code === 13900001 || code === 13900012
    if (stage === 'local_export_failed' && (accessDenied || reason === 'backup_local_directory_not_writable')) {
      explanation = 'backup_local_directory_not_writable'
    } else if (stage === 'file_export_failed' && accessDenied) {
      explanation = 'backup_export_access_denied_message'
    } else if (reason === 'backup_recovery_pending' || reason === 'backup_checkpoint_recovery_pending') {
      explanation = 'backup_restore_recovery_needed'
    } else if (reason === 'backup_restore_busy') {
      explanation = 'backup_data_busy'
    } else if (reason === 'backup_restore_storage_full') {
      explanation = 'backup_restore_storage_full'
    } else if (reason === 'reader_progress_save_failed') {
      explanation = 'backup_restore_progress_save_failed'
    } else if (reason === 'backup_version_unsupported') {
      explanation = 'backup_file_version_unsupported'
    } else if (reason === 'backup_current_data_read_failed') {
      explanation = 'backup_preview_local_data_unavailable'
    } else if (reason === 'offline_download_queue_read_failed') {
      explanation = 'backup_existing_download_queue_unreadable'
    } else if (reason === 'mihon_backup_no_library_data') {
      explanation = 'backup_mihon_empty'
    } else if (reason === 'backup_content_invalid' || reason === BACKUP_ENVELOPE_FAILURE_CODE ||
      reason === 'backup_invalid_file_header' || reason === 'backup_invalid_gzip' ||
      reason === 'backup_invalid_content_size' || reason === 'backup_file_read_incomplete' ||
      reason.startsWith('mihon_backup_')) {
      explanation = 'backup_file_invalid'
    }
    const message = explanation.length > 0 ? t(explanation) :
      `${t(fallback)}\n\n${tf('backup_failure_diagnostics', DiagnosticLogger.errorSummary(error))}`
    this.showInfoDialog(t(title), message)
  }

  private sameRestorePreview(request: number): boolean {
    return this.active && this.backupDialogShown && this.backupDialogRequest === request &&
      this.finishBackupDialogClose === undefined
  }

  private observeRestoreWrite(request: number): BackupRestoreWriteObserver {
    return (phase: BackupRestoreWritePhase): void => {
      if (!this.sameRestorePreview(request)) return
      this.restoreWritePhase = phase
      this.backupLoadingContent = phase === 'waiting' ? $r('app.string.backup_waiting_for_writes') :
        (this.selectedMihonBackup === undefined ? $r('app.string.backup_restore_in_progress') : $r('app.string.backup_import_in_progress'))
    }
  }

  private restoreConfirmLabel(): string {
    const mihon = this.selectedMihonBackup !== undefined
    if (this.busy) {
      if (this.restoreWritePhase === 'waiting') return t('backup_waiting_for_writes')
      if (this.restoreWritePhase === 'active') return t(mihon ? 'backup_import_in_progress' : 'backup_restore_in_progress')
      return t('backup_processing')
    }
    if (mihon) return t('mihon_import_confirm')
    return t(this.selectedEncryptedBackupPayload.length > 0 ? 'backup_decrypt_preview_action' : 'backup_restore_selected_action')
  }

  private saveAutomaticPreferences(patch: BackupAutomaticPreferencesPatch): void {
    if (this.automaticPreferencesState !== 'ready') return
    const field = patch.directoryUri !== undefined ? 'directoryUri' : Object.keys(patch)[0]
    if (JSON.stringify(this.pendingAutomaticPatches.get(field)) === JSON.stringify(patch)) return
    this.pendingAutomaticPatches.set(field, patch)
    // The backup service merges each patch against the latest persisted values
    // in its write queue. Unrelated rows can stay available while it saves.
    this.automaticPreferencesPending += 1
    const epoch = ++this.automaticPreferencesEpoch
    void this.backupService().saveAutomaticPreferences(patch)
      .then((preferencesValue: BackupAutomaticPreferences) => {
        void synchronizeBackgroundMaintenance(this.context()).catch((error: Error): void => {
          DiagnosticLogger.exception('maintenance', 'backup_schedule_failed', error)
        })
        if (epoch !== this.automaticPreferencesEpoch) return
        this.autoPreferences = preferencesValue
        this.showToast(t('backup_auto_saved_toast'))
      })
      .catch((error: Error) => {
        if (error.message === 'membership_pro_required') {
          this.showToast(t('membership_pro_required'))
          return
        }
        DiagnosticLogger.error('backup_management_page', 'auto_preferences_save_failed', '[BackupManagement] step=auto_preferences_save_failed code=backup_auto_preferences_failed')
        if (epoch === this.automaticPreferencesEpoch) {
          this.automaticPreferencesState = 'loading'
          this.loadAutomaticPreferences()
        }
        this.showInfoDialog(t('backup_settings_save_failed'), t('backup_try_again'))
      })
      .finally(() => {
        if (this.pendingAutomaticPatches.get(field) === patch) this.pendingAutomaticPatches.delete(field)
        this.automaticPreferencesPending -= 1
      })
  }

  private saveContentPreferences(preferencesValue: BackupContentPreferences): void {
    if (this.contentPreferencesState !== 'ready' || this.contentPreferencesSaving) return
    this.contentPreferencesEpoch += 1
    this.contentPreferencesSaving = true
    void this.backupService().saveContentPreferences(preferencesValue)
      .then(() => {
        this.contentPreferences = preferencesValue
        this.showToast(t('backup_content_saved_toast'))
      })
      .catch((_error: Error) => {
        DiagnosticLogger.error('backup_management_page', 'content_preferences_save_failed', '[BackupManagement] step=content_preferences_save_failed code=backup_content_preferences_failed')
        this.contentPreferencesState = 'failed'
        this.showInfoDialog(t('backup_settings_save_failed'), t('backup_try_again'))
      })
      .finally(() => { this.contentPreferencesSaving = false })
  }

  private choices(scope: string): string[] {
    return scope === 'restore' ? this.restoreParts : scope === 'save' ? this.draftParts : backupParts(this.contentPreferences)
  }

  private scopeKeys(): string[] {
    if (this.editingScope === 'restore') return this.availableParts
    return this.scopeGroups.reduce((all: string[], group: string[]): string[] => all.concat(group), [])
      .filter((key: string): boolean => key !== 'credentials' || this.editingScope === 'default' || this.encryptBackup)
  }

  private visibleGroup(index: number): string[] {
    const allowed = this.scopeKeys()
    return this.scopeGroups[index].filter((key: string): boolean => allowed.includes(key))
  }

  private scopeSummary(keys: string[], restoring: boolean = false): string {
    const visible = keys.filter((key: string): boolean => key !== 'credentials' || restoring || this.encryptBackup)
    if (visible.length === 0) return t('backup_preview_not_provided')
    const separator = t('backup_scope_separator')
    if (visible.length <= 3) return visible.map((key: string): string => t('backup_part_' + key)).join(separator)
    const groups: string[] = []
    this.scopeGroups.forEach((group: string[], index: number): void => {
      if (group.some((key: string): boolean => visible.includes(key))) groups.push(t('backup_part_' + this.scopeTitles[index]))
    })
    return groups.join(separator)
  }

  private groupSummary(index: number): string {
    const group = this.visibleGroup(index)
    const chosen = group.filter((key: string): boolean => this.scopeDraft.includes(key))
    if (!chosen.length) return t('backup_scope_none')
    if (chosen.length === group.length) return t('backup_scope_all')
    return tf('backup_scope_number', chosen.length)
  }

  // Only the settings sheet may persist choices. Suspend the dialog until native
  // dismissal finishes, keeping its picked file, decryption and passphrase draft.
  private async editScope(scope: string): Promise<void> {
    if (this.busy || this.editingScope || this.contentPreferencesSaving) return
    this.editingScope = scope
    this.setScopeDraft(this.choices(scope))
    this.expandedGroup = this.visibleGroup(0).length ? 0 : this.scopeGroups.findIndex((_group: string[], i: number): boolean =>
      this.visibleGroup(i).length > 0)
    this.scopeProgress = this.scopeTarget(this.expandedGroup)
    if (scope !== 'default') {
      this.suspendForSelection = true
      await this.closeBackupDialog()
      this.suspendForSelection = false
    }
    if (!this.active) {
      this.finishScope()
      return
    }
    this.scopeSheetShown = true
  }

  private scopeTarget(group: number): number[] {
    return this.scopeTitles.map((_name: string, index: number): number => index === group ? 1 : 0)
  }

  private stopScopeMotion(): void {
    const animator = this.scopeAnimator
    this.scopeAnimator = undefined
    animator?.cancel()
  }

  private toggleScopeGroup(index: number): void {
    this.stopScopeMotion()
    // One clock for every visible body and arrow. Interrupting A -> B -> C
    // must retain both partial heights, including a group already closing.
    const start = this.scopeProgress
    this.expandedGroup = this.expandedGroup === index ? -1 : index
    const end = this.scopeTarget(this.expandedGroup)
    const distance = start.reduce((max: number, value: number, i: number): number =>
      Math.max(max, Math.abs(end[i] - value)), 0)
    if (distance === 0 || connectLibraryCoverLayout().layoutMotion === 'off') {
      this.scopeProgress = end
      return
    }
    const ui = this.getUIContext()
    const animator = ui.createAnimator({
      duration: Math.max(1, appMotion().duration(LIST_DISCLOSURE_MS * distance)),
      easing: 'ease-in-out', delay: 0, fill: 'forwards', direction: 'normal', iterations: 1, begin: 0, end: 1,
    })
    this.scopeAnimator = animator
    animator.onFrame = (fraction: number): void => {
      if (this.scopeAnimator !== animator) return
      this.scopeProgress = start.map((value: number, i: number): number => value + (end[i] - value) * fraction)
    }
    animator.onFinish = (): void => {
      if (this.scopeAnimator !== animator) return
      this.scopeAnimator = undefined
      this.scopeProgress = end
    }
    if (this.expandedGroup < 0 || start[index] > 0) {
      animator.play()
      return
    }
    // Let the incoming rows measure once at zero height before either side moves.
    ui.postFrameCallback(new LibraryGridFrame((): void => {
      if (this.scopeAnimator !== animator) return
      ui.postFrameCallback(new LibraryGridFrame((): void => {
        if (this.scopeAnimator === animator) animator.play()
      }))
    }))
  }

  private finishScope(): void {
    this.stopScopeMotion()
    const scope = this.editingScope
    this.scopeSheetShown = false
    this.scopeMenuShown = false
    this.editingScope = ''
    this.scopeDraft = []
    if (!this.active) {
      this.clearSaveDialog()
      this.clearRestorePreview()
    } else if (scope === 'save' || scope === 'restore') {
      this.openBackupDialog(scope)
    }
  }

  private toggleScopeKey(key: string): void {
    this.scopeDraft = this.scopeDraft.includes(key) ?
      this.scopeDraft.filter((item: string): boolean => item !== key) : this.scopeDraft.concat([key])
  }

  private setScopeDraft(keys: string[]): void {
    const allowed = this.scopeKeys()
    this.scopeDraft = keys.filter((key: string): boolean => allowed.includes(key))
  }

  private confirmScope(): void {
    if (!this.scopeDraft.some((key: string): boolean => key !== 'credentials' || this.editingScope === 'restore' || (this.editingScope === 'save' && this.encryptBackup))) return
    const next = this.scopeDraft.slice()
    if (this.editingScope === 'save') {
      // The credential choice only appears when encryption is enabled.
      if (!this.encryptBackup && this.draftParts.includes('credentials') && !next.includes('credentials')) next.push('credentials')
      this.draftParts = next
    } else if (this.editingScope === 'restore') {
      this.restoreParts = next
    } else if (this.editingScope === 'default') {
      const value = contentForParts(next)
      if (backupParts(value).join() !== backupParts(this.contentPreferences).join()) this.saveContentPreferences(value)
    }
    this.scopeSheetShown = false
  }

  private exportCustomCovers(): void {
    if (this.busy || this.backupDialogShown || this.contentPreferencesSaving) return
    this.clearSaveDialog()
    this.saveToFile = true
    this.draftParts = ['covers']
    this.openBackupDialog('save')
  }

  private initRestoreParts(preview: BackupImportPreview): void {
    this.availableParts = (preview.parts ?? STANDARD_PARTS).filter((key: string): boolean =>
      (key !== 'ai' || preview.hasAiConfiguration === true) &&
      (key !== 'chapterOrders' || preview.hasChapterOrders === true) &&
      (key !== 'footprints' || preview.hasFootprints === true) &&
      (key !== 'credentials' || preview.encrypted) && (key !== 'queue' || preview.hasDownloadQueueCount === true) &&
      (key !== 'tracker' || preview.hasTrackerMappingCount === true))
    this.restoreParts = this.availableParts.slice()
  }

  private selectedRestoreParts(): string[] | undefined {
    return !this.selectedBackupPreview?.parts && this.restoreParts.length === this.availableParts.length ? undefined : this.restoreParts
  }

  private selectAutomaticDirectory(): void {
    if (this.busy) return
    this.busy = true
    void selectAutomaticBackupDirectory(this.context())
      .then((selection: AutomaticBackupDirectorySelection | undefined): void => {
        if (selection !== undefined) this.saveAutomaticPreferences({ directoryUri: selection.uri, directoryOwnedModes: selection.ownedModes })
      }).catch((error: Error): void => {
        DiagnosticLogger.exception('backup', 'automatic_directory_failed', error)
        this.showToast(t('backup_auto_directory_select_failed'))
      })
      .finally(() => { this.busy = false })
  }

  private setAutomaticBackupEnabled(enabled: boolean): void {
    if (this.busy || this.automaticPreferencesState !== 'ready' ||
      (this.automaticPreferencesPending === 0 && enabled === this.autoPreferences.enabled)) return
    this.saveAutomaticPreferences({ enabled })
  }

  private setAutomaticBackupInterval(intervalHours: number): void {
    if (this.busy || (this.automaticPreferencesPending === 0 && intervalHours === this.autoPreferences.intervalHours)) return
    this.saveAutomaticPreferences({ intervalHours })
  }

  private setAutomaticBackupRetention(retentionCount: number): void {
    if (this.busy || (this.automaticPreferencesPending === 0 && retentionCount === this.autoPreferences.retentionCount)) return
    this.saveAutomaticPreferences({ retentionCount })
  }

  private runAutomaticBackupNow(): void {
    if (this.busy) {
      return
    }
    this.busy = true
    console.info('[BackupManagement] step=auto_run_now_start')
    void this.withBackupLoading($r('app.string.backup_creating_file'), () => this.backupService().runAutomaticLocalBackupNow())
      .then((result: BackupAutomaticRunResult) => {
        this.loadAutomaticPreferences()
        this.loadLocalBackups()
        if (result.preferences.cloudEnabled === true && this.membership.hasProAccess()) this.loadCloudBackups()
        if (result.ran) {
          if (result.warningCode !== undefined) {
            this.showToast(backupAutomaticLastFailureText(result.preferences))
          } else {
            this.showToast(t('backup_local_saved_toast'))
          }
        } else if (result.failureCode !== undefined) {
          this.showInfoDialog(t('backup_auto_run_failed_title'), backupAutomaticLastFailureText(result.preferences))
        } else {
          this.showToast(t('backup_auto_skipped_toast'))
        }
      })
      .catch((error: Error) => {
        this.showBackupFailure('backup_auto_run_failed_title', 'backup_auto_run_failed_message', 'auto_run_now_failed', error)
      })
      .finally(() => {
        this.busy = false
      })
  }

  private openSaveDialog(fileName: string = '', draft?: BackupSaveDraft): void {
    if (this.busy || this.backupDialogShown || (fileName.length === 0 && this.contentPreferencesSaving)) return
    this.clearSaveDialog()
    if (!fileName && !draft) this.draftParts = backupParts(this.contentPreferences)
    this.exportFileName = fileName
    if (draft !== undefined) {
      this.saveToFile = draft.saveToFile
      this.encryptBackup = draft.encrypted
      this.exportPassphrase = draft.passphrase
      this.exportPassphraseConfirm = draft.confirmation
    }
    this.openBackupDialog('save')
  }

  private openAutomaticEncryptionDialog(): void {
    if (this.busy || this.backupDialogShown || this.automaticPreferencesPending > 0) return
    this.clearSaveDialog()
    this.encryptBackup = true
    this.openBackupDialog('automaticEncryption')
  }

  private async saveAutomaticEncryption(passphrase?: string): Promise<void> {
    this.busy = true
    const epoch = ++this.automaticPreferencesEpoch
    try {
      await this.backupService().saveAutomaticEncryption(passphrase)
      if (!this.active) return
      this.automaticEncryptionConfigured = passphrase !== undefined
      await this.closeBackupDialog()
      this.showToast(t('backup_auto_saved_toast'))
    } catch (error) {
      if (this.active && epoch === this.automaticPreferencesEpoch) {
        this.passphraseError = t((error as Error).message === 'backup_auto_passphrase_too_long' ?
          'backup_auto_passphrase_too_long' : 'backup_auto_passphrase_save_failed')
        if (passphrase === undefined) this.showToast(this.passphraseError)
      }
    } finally {
      this.busy = false
    }
  }

  private openBackupDialog(kind: 'save' | 'restore' | 'automaticEncryption'): void {
    const request = ++this.backupDialogRequest
    this.backupDialog = kind
    this.backupDialogShown = true
    const prompt = this.getUIContext().getPromptAction()
    void prompt.openCustomDialog(komaCustomDialogOptions({
      alignment: DialogAlignment.Center,
      autoCancel: true,
      builder: () => { this.BackupDialogContent() },
      onWillDismiss: (action: DismissDialogAction): void => {
        if (!this.busy) action.dismiss()
      },
      onDidDisappear: (): void => {
        if (request === this.backupDialogRequest) this.resetBackupDialog()
      },
    })).then((id: number): void => {
      if (request === this.backupDialogRequest && this.backupDialogShown) {
        this.backupDialogId = id
        if (this.finishBackupDialogClose !== undefined) prompt.closeCustomDialog(id)
      } else {
        prompt.closeCustomDialog(id)
      }
    }).catch((): void => {
      if (request === this.backupDialogRequest) this.resetBackupDialog()
    })
  }

  private resetBackupDialog(): void {
    this.backupDialogId = -1
    this.backupDialogShown = false
    if (!this.suspendForSelection) {
      this.clearSaveDialog()
      this.clearRestorePreview()
    }
    const finishClose = this.finishBackupDialogClose
    this.finishBackupDialogClose = undefined
    finishClose?.()
  }

  private closeBackupDialog(): Promise<void> {
    if (!this.backupDialogShown || this.finishBackupDialogClose !== undefined) return Promise.resolve()
    // Leave the mounted dialog's content intact until the native dismissal has completed.
    return new Promise<void>((resolve: () => void) => {
      this.finishBackupDialogClose = resolve
      if (this.backupDialogId >= 0) {
        this.getUIContext().getPromptAction().closeCustomDialog(this.backupDialogId)
      }
    })
  }

  private animateBackupDisclosure(update: () => void): void {
    const request = this.backupDialogRequest
    // Let the HDS row release its native click callback before relayout can replace it.
    setTimeout((): void => {
      if (request !== this.backupDialogRequest || !this.backupDialogShown ||
        this.finishBackupDialogClose !== undefined) return
      this.getUIContext().animateTo({ duration: BACKUP_DISCLOSURE_DURATION_MS, curve: Curve.FastOutSlowIn }, update)
    }, 0)
  }

  private clearSaveDialog(): void {
    this.exportPassphrase = ''
    this.exportPassphraseConfirm = ''
    this.passphraseError = ''
    this.exportFileName = ''
    this.encryptBackup = false
    this.saveToFile = false
  }

  private submitBackupSave(): void {
    if (this.busy || (this.exportFileName.length === 0 && this.contentPreferencesSaving)) return
    let passphrase: string | undefined = undefined
    if (this.encryptBackup) {
      if (this.exportPassphrase.length < BACKUP_PASSPHRASE_MIN_LENGTH) {
        this.passphraseError = t('backup_passphrase_too_short')
        return
      }
      if (this.exportPassphrase !== this.exportPassphraseConfirm) {
        this.passphraseError = t('backup_passphrase_mismatch')
        return
      }
      passphrase = this.exportPassphrase
    }
    if (this.backupDialog === 'automaticEncryption') {
      void this.saveAutomaticEncryption(passphrase)
      return
    }
    if (!this.exportFileName && !this.draftParts.some((key: string): boolean => key !== 'credentials' || this.encryptBackup)) {
      this.showToast(t('backup_part_required'))
      return
    }
    const fileName = this.exportFileName
    if (this.saveToFile || fileName.length > 0) {
      this.exportBackupFile(fileName, passphrase)
    } else {
      void this.createLocalBackup(passphrase)
    }
  }

  private exportBackupFile(fileName: string, passphrase?: string): void {
    if (this.busy) return
    const draft = this.backupSaveDraft()
    // The system picker owns its dialog. Reopen the same draft when the user cancels it.
    this.busy = true
    const dismissed = draft === undefined ? Promise.resolve() : this.closeBackupDialog()
    const service = this.backupService()
    // A named record exports its saved snapshot. Creating straight to a file does not write a local record.
    const prepareMessage = fileName.length > 0 && passphrase === undefined ?
      $r('app.string.backup_reading_file') : $r('app.string.backup_creating_file')
    const observe = (phase: BackupExportPhase): Promise<void> => phase === 'picker' ? this.closeBackupLoading() :
      this.showBackupLoading($r('app.string.backup_saving_file'))
    void dismissed.then(() => this.withBackupLoading(prepareMessage, (): Promise<string | undefined> => {
      if (fileName.length > 0) return service.exportLocalCopyToPicker(fileName, passphrase, observe)
      return passphrase === undefined ? service.exportToPicker(contentForParts(this.draftParts), observe) :
        service.exportEncryptedToPicker(passphrase, contentForParts(this.draftParts), observe)
    }))
      .then((uri: string | undefined) => {
        if (uri !== undefined) {
          this.showToast(t('backup_dialog_exported_title'))
        } else if (draft !== undefined && this.active) {
          this.busy = false
          this.openSaveDialog(fileName, draft)
        }
      })
      .catch((error: Error) => {
        this.showBackupFailure('backup_dialog_export_failed_title', 'backup_export_file_failed_message', 'file_export_failed', error)
      })
      .finally(() => { this.busy = false })
  }

  private backupSaveDraft(): BackupSaveDraft | undefined {
    if (!this.backupDialogShown) return undefined
    return { saveToFile: this.saveToFile, encrypted: this.encryptBackup,
      passphrase: this.exportPassphrase, confirmation: this.exportPassphraseConfirm }
  }

  private async createLocalBackup(passphrase?: string): Promise<void> {
    if (this.busy || this.contentPreferencesSaving) return
    const draft = this.backupSaveDraft()
    this.busy = true
    try {
      await this.closeBackupDialog()
      const service = this.backupService()
      // Both manual creation and the scheduler read the same saved content preferences.
      await this.withBackupLoading($r('app.string.backup_creating_file'), () =>
        passphrase === undefined ? service.exportLocal(contentForParts(this.draftParts)) : service.exportEncryptedLocal(passphrase, contentForParts(this.draftParts)))
      if (this.active) {
        this.loadLocalBackups()
        this.showToast(t('backup_local_saved_toast'))
      }
    } catch (error) {
      if (this.active) {
        this.busy = false
        if (draft !== undefined) this.openSaveDialog('', draft)
        this.showBackupFailure('backup_dialog_create_failed_title', 'backup_export_local_failed_message', 'local_export_failed', error as Error)
      }
    } finally {
      this.busy = false
    }
  }

  private openRestorePreview(selection: BackupImportSelectionPreview, name: string): void {
    this.clearRestorePreview()
    if (selection.preview.encrypted && !selection.preview.decrypted) {
      this.selectedEncryptedBackupPayload = selection.payload
    } else {
      this.selectedBackupPayload = selection.payload
    }
    this.initRestoreParts(selection.preview)
    this.selectedBackupPreview = selection.preview
    this.selectedBackupName = name
    this.openBackupDialog('restore')
  }

  private clearRestorePreview(): void {
    this.selectedBackupPayload = ''
    this.selectedEncryptedBackupPayload = ''
    this.selectedBackupPreview = undefined
    this.selectedMihonBackup = undefined
    this.selectedBackupName = ''
    this.showPreviewDetails = false
    this.importPassphrase = ''
  }

  private async showBackupLoading(content: Resource): Promise<void> {
    if (!this.active) return
    this.backupLoadingContent = content
    const prompt = this.getUIContext().getPromptAction()
    let didAppear: () => void = () => {}
    let didDisappear: () => void = () => {}
    const visible = new Promise<void>((resolve: () => void) => { didAppear = resolve })
    const dismissed = new Promise<void>((resolve: () => void) => { didDisappear = resolve })
    let closed = false
    try {
      const id = await prompt.openCustomDialog(komaLoadingDialogOptions({
        alignment: DialogAlignment.Center,
        autoCancel: false,
        onWillDismiss: (_action: DismissDialogAction): void => {},
        onDidAppear: (): void => { didAppear() },
        onDidDisappear: (): void => { closed = true; didAppear(); didDisappear() },
        builder: () => { this.BackupLoadingDialog() },
      }))
      this.finishBackupLoading = (): Promise<void> => {
        if (!closed) prompt.closeCustomDialog(id)
        return dismissed
      }
      if (!this.active) await this.closeBackupLoading()
      // Opening returns an ID before the loading dialog has painted.
      await visible
    } catch (_error) {
      // The backup operation can still run if the system cannot show the indicator.
    }
  }

  /** A disabled action prevents repeat submission. The loading dialog owns
   * feedback until the work completes or a system picker takes over. */
  private async withBackupLoading<T>(content: Resource, operation: () => Promise<T>): Promise<T> {
    try {
      await this.showBackupLoading(content)
      return await operation()
    } finally {
      await this.closeBackupLoading()
    }
  }

  @Builder
  private BackupLoadingDialog() {
    LoadingDialogV2({ content: this.backupLoadingContent })
  }

  private async closeBackupLoading(): Promise<void> {
    const finish = this.finishBackupLoading
    this.finishBackupLoading = undefined
    await finish?.()
  }

  private async importBackup(): Promise<void> {
    if (this.busy) return
    this.busy = true
    try {
      const selection: BackupFileSelection | undefined = await this.backupService()
        .selectImportPreviewFromPicker((): Promise<void> => this.showBackupLoading($r('app.string.backup_reading_file')))
      await this.closeBackupLoading()
      if (!this.active) return
      if (selection?.mihon !== undefined) {
        this.clearRestorePreview()
        this.selectedMihonBackup = selection.mihon
        this.openBackupDialog('restore')
      } else if (selection?.koma !== undefined) this.openRestorePreview(selection.koma, '')
    } catch (error) {
      await this.closeBackupLoading()
      this.showBackupFailure('backup_dialog_preview_failed_title', 'backup_preview_failed_message', 'preview_failed', error as Error)
    } finally {
      this.busy = false
    }
  }

  private runMihonImport(): void {
    const backup = this.selectedMihonBackup?.bytes
    if (backup === undefined || this.busy) return
    const request = this.backupDialogRequest
    const isCurrent = (): boolean => this.sameRestorePreview(request)
    this.busy = true
    void this.withBackupLoading($r('app.string.backup_import_in_progress'), () =>
      new MihonImportService(this.context(), this.libraryStore).importBackup(backup, isCurrent, this.observeRestoreWrite(request)))
      .then(async (result: MihonImportResult): Promise<void> => {
        let refreshFailed = result.refreshFailed === true
        try {
          await this.closeBackupDialog()
          this.onMihonImported()
        } catch (error) {
          refreshFailed = true
          DiagnosticLogger.exception('backup_management_page', 'mihon_refresh_failed', error as Error)
        }
        if (this.active) this.showToast(t(refreshFailed ? 'backup_mihon_refresh_failed' : 'mihon_import_finished'))
      }, (error: Error): void => {
        this.showBackupFailure('backup_dialog_import_failed_title', 'backup_mihon_import_failed_message', 'mihon_import_failed', error)
      })
      .finally((): void => {
        this.restoreWritePhase = undefined
        this.busy = false
      })
  }

  private isGeneratedBackupName(record: BackupLocalFileRecord): boolean {
    return record.preview.exportedAt > 0 && /^koma-(?:backup-\d{13}(?:-\d+)?|auto-\d{13}-\d+)$/.test(record.displayName)
  }

  private backupDate(preview: BackupLocalFilePreview): string {
    if (preview.exportedAt <= 0) return preview.exportedAtText
    return this.backupDateAt(preview.exportedAt)
  }

  private backupDateAt(exportedAt: number): string {
    return appDateTime(exportedAt, true, this.languageState.effectiveLocale)
  }

  private backupRecordTitle(record: BackupLocalFileRecord): string {
    return this.isGeneratedBackupName(record) ? this.backupDate(record.preview) : record.displayName
  }

  private selectLocalBackup(record: BackupLocalFileRecord): void {
    this.selectBackupForRestore(() => this.backupService().selectLocalBackup(record.fileName),
      this.isGeneratedBackupName(record) ? '' : record.displayName, false)
  }

  private selectBackupForRestore(read: () => Promise<BackupImportSelectionPreview>, displayName: string, cloud: boolean): void {
    if (this.busy) return
    this.busy = true
    void this.withBackupLoading($r('app.string.backup_reading_file'), read)
      .then((selection: BackupImportSelectionPreview) => {
        if (this.active) this.openRestorePreview(selection, displayName)
      })
      .catch((error: Error) => {
        this.showBackupFailure('backup_dialog_preview_failed_title', cloud ? 'backup_cloud_read_failed' : 'backup_preview_failed_message',
          cloud ? 'cloud_preview_failed' : 'local_preview_failed', error)
      })
      .finally(() => { this.busy = false })
  }

  private startRenameLocalBackup(record: BackupLocalFileRecord): void {
    if (this.busy) return
    this.editingLocalBackupFileName = record.fileName
    this.editingLocalBackupName = this.isGeneratedBackupName(record) ? '' : record.displayName
  }

  private cancelRenameLocalBackup(): void {
    this.editingLocalBackupFileName = ''
    this.editingLocalBackupName = ''
  }

  private persistRenameLocalBackup(): void {
    if (this.busy || this.editingLocalBackupFileName.length === 0 || this.editingLocalBackupName.trim().length === 0) {
      return
    }
    this.busy = true
    const fileName = this.editingLocalBackupFileName
    const displayName = this.editingLocalBackupName
    console.info('[BackupManagement] step=local_rename_start')
    void this.withBackupLoading($r('app.string.backup_renaming_file'), () => this.backupService().renameLocalBackup(fileName, displayName))
      .then((_record: BackupLocalFileRecord) => {
        this.cancelRenameLocalBackup()
        this.loadLocalBackups()
        this.showToast(t('backup_local_renamed_toast'))
      })
      .catch((_error: Error) => {
        DiagnosticLogger.error('backup_management_page', 'local_rename_failed', '[BackupManagement] step=local_rename_failed code=backup_local_rename_failed')
        this.showInfoDialog(t('backup_local_rename_failed_title'), t('backup_try_again'))
      })
      .finally(() => {
        this.busy = false
      })
  }

  private confirmDeleteLocalBackup(record: BackupLocalFileRecord): void {
    if (this.busy) return
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: t('backup_local_delete_title'),
      message: tf('backup_local_delete_message', this.backupRecordTitle(record)),
      autoCancel: true,
      primaryButton: {
        value: t('common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: t('backup_local_delete_action'),
        fontColor: $r('app.color.koma_danger'),
        action: () => {
          this.deleteLocalBackup(record.fileName)
        },
      },
    }))
  }

  private deleteLocalBackup(fileName: string): void {
    if (this.busy) {
      return
    }
    this.busy = true
    console.info('[BackupManagement] step=local_delete_start')
    void this.withBackupLoading($r('app.string.backup_deleting_file'), () => this.backupService().deleteLocalBackup(fileName))
      .then(() => {
        this.loadLocalBackups()
        this.showToast(t('backup_local_deleted_toast'))
      })
      .catch((_error: Error) => {
        DiagnosticLogger.error('backup_management_page', 'local_delete_failed', '[BackupManagement] step=local_delete_failed code=backup_local_delete_failed')
        this.showInfoDialog(t('backup_local_delete_failed_title'), t('backup_try_again'))
      })
      .finally(() => {
        this.busy = false
      })
  }

  private decryptSelectedBackup(): void {
    if (this.busy || this.selectedEncryptedBackupPayload.length === 0) {
      return
    }
    if (this.importPassphrase.length < 8) {
      this.showInfoDialog(t('backup_dialog_decrypt_blocked_title'), t('backup_enter_passphrase'))
      return
    }
    const passphrase = this.importPassphrase
    const payload = this.selectedEncryptedBackupPayload
    const request = this.backupDialogRequest
    this.busy = true
    console.info('[BackupManagement] step=decrypt_preview_start')
    void this.withBackupLoading($r('app.string.backup_decrypting_file'), () => this.backupService().decryptPreview(payload, passphrase))
      .then((selection: BackupImportSelectionPreview) => {
        if (!this.sameRestorePreview(request)) return
        this.selectedBackupPayload = selection.payload
        this.initRestoreParts(selection.preview)
        this.selectedBackupPreview = selection.preview
        this.selectedEncryptedBackupPayload = ''
        this.importPassphrase = ''
      })
      .catch((error: Error) => {
        if (!this.sameRestorePreview(request)) return
        const code = error.message
        if (code === BACKUP_DECRYPT_FAILURE_CODE) {
          DiagnosticLogger.warn('backup_management_page', code, 'step=decrypt')
          this.showInfoDialog(t('backup_dialog_decrypt_failed_title'), t('backup_decrypt_failed_message'))
          return
        }
        const reason = code === 'backup_version_unsupported' || code === 'backup_current_data_read_failed' ? code :
          (code === BACKUP_ENVELOPE_FAILURE_CODE ? 'backup_encrypted_file_invalid' : 'backup_content_invalid')
        DiagnosticLogger.warn('backup_management_page', reason, 'step=preview')
        this.showInfoDialog(t('backup_dialog_preview_failed_title'), t(reason))
      })
      .finally(() => {
        this.busy = false
      })
  }

  private restoreSelectedBackup(): void {
    const preview = this.selectedBackupPreview
    if (this.busy || this.selectedBackupPayload.length === 0 || preview === undefined) {
      return
    }
    if (!this.restoreParts.length) {
      this.showToast(t('backup_part_required'))
      return
    }
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: t('backup_restore_confirm_title'),
      message: this.restoreConfirmationMessage(preview),
      autoCancel: true,
      primaryButton: {
        value: t('common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: t('backup_restore_confirm_action'),
        fontColor: $r('app.color.koma_danger'),
        action: () => {
          this.runRestoreSelectedBackup()
        },
      },
    }))
  }

  private restorePolicy(): string {
    if (this.restoreParts.length === 1 && this.restoreParts[0] === 'covers') return t('backup_restore_covers_only')
    return t('backup_part_policy')
  }

  private restoreConfirmationMessage(preview: BackupImportPreview): string {
    if (preview.parts || this.selectedRestoreParts()) {
      return this.scopeSummary(this.restoreParts, true) +
        '\n\n' + this.restorePolicy()
    }
    return `${tf(
      'backup_restore_confirm_message',
      preview.libraryAddCount,
      preview.libraryConflictCount,
      preview.progressAddCount,
      preview.progressConflictCount,
    )}\n\n${backupImportConflictPolicy()}`
  }

  private runRestoreSelectedBackup(): void {
    if (this.busy || this.selectedBackupPayload.length === 0) {
      return
    }
    const request = this.backupDialogRequest
    const isCurrent = (): boolean => this.sameRestorePreview(request)
    const observe = this.observeRestoreWrite(request)
    const payload = this.selectedBackupPayload
    const decrypted = this.selectedBackupPreview?.encrypted === true && this.selectedBackupPreview?.decrypted === true
    this.busy = true
    console.info('[BackupManagement] step=import_start')
    const importPromise = this.withBackupLoading($r('app.string.backup_restore_in_progress'), () =>
      decrypted ? this.backupService().importDecrypted(payload, isCurrent, observe, this.selectedRestoreParts()) :
        this.backupService().import(payload, isCurrent, observe, this.selectedRestoreParts()))
    void importPromise
      .then(async (result: BackupRestoreCompletion): Promise<void> => {
        let refreshFailed = result.refreshFailed
        try {
          this.onRefreshRevision()
          this.onRestoreCompleted()
        } catch (error) {
          refreshFailed = true
          DiagnosticLogger.exception('backup_management_page', 'restore_refresh_failed', error as Error)
        }
        let message = t(refreshFailed ? 'backup_imported_refresh_failed' : 'backup_imported_message')
        if (result.cleanupFailed) message += '\n\n' + t('backup_imported_cleanup_failed')
        try {
          await this.closeBackupDialog()
          this.showInfoDialog(t('backup_dialog_imported_title'), message)
        } catch (_error) { this.showToast(message) }
      }, (error: Error): void => {
        this.showBackupFailure('backup_restore_failed_title', 'backup_restore_failed_message', 'restore_failed', error)
      })
      .finally(() => {
        this.restoreWritePhase = undefined
        this.busy = false
      })
  }

  @Builder
  private BackupActions() {
    GroupedListSection() {
      ConciseListRow({ title: t('backup_task_create'), leadingIcon: $r('sys.symbol.plus'),
        isEnabled: this.contentPreferencesState === 'ready' && !this.contentPreferencesSaving, action: () => { this.openSaveDialog() } })
      ListDivider()
      ConciseListRow({ title: t('backup_scope_export'), leadingIcon: $r('sys.symbol.book'),
        action: () => { this.exportCustomCovers() } })
      ListDivider()
      ConciseListRow({ title: t('backup_restore_from_file'), leadingIcon: $r('sys.symbol.doc_plaintext'),
        action: () => { void this.importBackup() } })
    }
  }

  @Builder
  private BackupDialogContent() {
    if (this.backupDialog === 'restore') {
      this.RestorePreviewDialog()
    } else {
      this.BackupSaveDialog()
    }
  }

  @Builder
  private SaveDestinationMenu(select: (action: () => void) => void) {
    Menu() {
      MenuItem({ content: t('backup_destination_koma'),
        symbolEndIcon: !this.saveToFile ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
        .onClick(() => { select(() => { if (!this.busy) this.saveToFile = false }) })
      MenuItem({ content: t('backup_destination_file'),
        symbolEndIcon: this.saveToFile ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
        .onClick(() => { select(() => { if (!this.busy) this.saveToFile = true }) })
    }
  }

  @Builder
  private BackupSaveOptions() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      if (this.backupDialog === 'save' && !this.exportFileName) {
        ConciseListRow({ title: t('backup_create_destination'),
          trailingText: t(this.saveToFile ? 'backup_destination_file' : 'backup_destination_koma'),
          trailingDropdown: true, dropdownMenuEnabled: true,
          dropdownMenuBuilder: (select: (action: () => void) => void) => { this.SaveDestinationMenu(select) } })
        this.ScopeRow('save')
      }
      ConciseListRow({ title: t('backup_create_encrypted_choice'), showChevron: false,
        hasSwitch: true, checked: this.encryptBackup,
        switchAction: (enabled: boolean) => {
          if (this.busy || enabled === this.encryptBackup) return
          this.animateBackupDisclosure(() => {
            this.encryptBackup = enabled
            this.exportPassphrase = ''
            this.exportPassphraseConfirm = ''
            this.passphraseError = ''
          })
        } })
      if (this.encryptBackup) {
        Column({ space: ThemeConstants.SPACE_SM }) {
          KomaFormTextField({ dialogFocus: this.saveFocus, label: t('backup_passphrase_label'), value: this.exportPassphrase, isPassword: true,
            change: (value: string) => { if (!this.busy) { this.exportPassphrase = value; this.passphraseError = '' } } })
          KomaFormTextField({ dialogFocus: this.saveFocus, label: t('backup_passphrase_confirm_label'), value: this.exportPassphraseConfirm, isPassword: true,
            validationError: this.passphraseError || undefined,
            change: (value: string) => { if (!this.busy) { this.exportPassphraseConfirm = value; this.passphraseError = '' } } })
          Text(t('backup_passphrase_too_short') + '\n' + t(this.backupDialog === 'automaticEncryption' ?
            'backup_auto_passphrase_help' : 'backup_passphrase_recovery_warning'))
            .width('100%').fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY)
        }.width('100%').transition(TransitionEffect.OPACITY)
      } else if (this.saveToFile || this.exportFileName.length > 0) {
        Text(backupUnencryptedExportWarning())
          .width('100%').fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY)
          .transition(TransitionEffect.OPACITY)
      }
    }.width('100%').clip(true)
  }

  @Builder
  private BackupSaveDialog() {
    CustomContentDialogV2({
      primaryTitle: t(this.backupDialog === 'automaticEncryption' ? 'backup_auto_encryption' :
        (this.exportFileName ? 'backup_export_copy' : this.saveToFile && this.draftParts.length === 1 &&
          this.draftParts[0] === 'covers' ? 'backup_scope_export' : 'backup_task_create')),
      contentBuilder: () => { this.BackupSaveDialogContent() },
    })
  }

  @Builder
  private BackupSaveDialogContent() {
    Flex({ direction: FlexDirection.Column }) {
      // With the IME visible the form can exceed the dialog's available height.
      // Let the options scroll and keep the action row within the native dialog.
      Scroll() {
        this.BackupSaveOptions()
      }
      .onWillStartDragging((): void => { dismissInputOnDrag(this.getUIContext(), undefined, this.saveFocus) })
      .width('100%')
      .height('auto')
      .flexShrink(1)
      .edgeEffect(EdgeEffect.None)
      KomaDialogActionRow({
        confirmLabel: t(this.saveToFile || this.exportFileName.length > 0 ?
          (this.encryptBackup ? 'backup_create_destination_file' : 'backup_unencrypted_confirm_action') : 'common_save'),
        cancel: () => { if (!this.busy) void this.closeBackupDialog() },
        confirm: () => { this.submitBackupSave() },
      }).flexShrink(0)
    }.width('100%').height('auto')
  }

  @Builder
  private TechnicalDetailsCard() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      ConciseListRow({ title: t('backup_technical_details'), showChevron: false,
        trailingText: t(this.showTechnicalDetails ? 'common_collapse' : 'common_expand'),
        action: () => {
          setTimeout((): void => {
            if (!this.active || this.busy) return
            this.getUIContext().animateTo({ duration: BACKUP_DISCLOSURE_DURATION_MS, curve: Curve.FastOutSlowIn }, () => {
              this.showTechnicalDetails = !this.showTechnicalDetails
            })
          }, 0)
        } })
      if (this.showTechnicalDetails) {
        Column({ space: ThemeConstants.SPACE_MD }) {
          this.StatusCard()
          this.StorageNoteCard()
        }.width('100%').transition(TransitionEffect.OPACITY)
      }
    }
    .width('100%')
  }

  @Builder
  private StatusCard() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      // 限制标签宽度，让长值在剩余空间内换行。
      Row({ space: ThemeConstants.SPACE_MD }) {
        Text(t('backup_current_schema'))
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeConstants.TEXT_PRIMARY)
          .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
          .constraintSize({ maxWidth: '48%' })
        Text(`v${BACKUP_SCHEMA_VERSION}`)
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor(ThemeConstants.BRAND_PRIMARY)
          .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
          .textAlign(TextAlign.End)
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      Row({ space: ThemeConstants.SPACE_MD }) {
        Text(t('backup_supported_versions'))
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor(ThemeConstants.TEXT_PRIMARY)
          .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
          .constraintSize({ maxWidth: '48%' })
        Text(this.acceptedSchemaText())
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
          .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
          .textAlign(TextAlign.End)
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      Text(backupEncryptionPlanLabel())
        .width('100%')
        .fontSize(ThemeConstants.FONT_SIZE_META)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
        .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
    }
    .width('100%')
    .padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG, top: ThemeConstants.SPACE_LG, bottom: ThemeConstants.SPACE_LG })
    .borderRadius(ThemeConstants.RADIUS_CARD)
    .backgroundColor(this.inModal ? komaModalCardSurface() : ThemeConstants.CARD)
  }

  private positionBackupSection(): void {
    // Search positions the same page without creating, importing or changing a preference.
    const index = BACKUP_SECTIONS.indexOf(this.searchTarget === 'backup-content' ? 'backup-automatic' : this.searchTarget)
    if (index < 0) return
    const inset = (this.inModal ? 0 : this.backupSafeArea.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT) +
      ThemeConstants.SPACE_MD
    // The shared scaffold owns the first spacer item.
    this.backupScroller.scrollToIndex(index + 1, false, ScrollAlign.START, { extraOffset: LengthMetrics.vp(-inset) })
  }

  @Builder
  private ScopeRow(scope: string) {
    ConciseListRow({ title: t('backup_scope_' + scope),
      subtitle: this.scopeSummary(this.choices(scope), scope === 'restore'),
      isEnabled: !this.busy && !this.contentPreferencesSaving,
      action: () => { void this.editScope(scope) } })
  }

  @Builder
  private ScopeMenu(select: (action: () => void) => void) {
    Menu() {
      MenuItem({ content: t('backup_part_covers') })
        .onClick(() => { select(() => { this.setScopeDraft(['covers']) }) })
      MenuItem({ content: t('backup_part_light') })
        .onClick(() => { select(() => { this.setScopeDraft(['shelf', 'progress', 'bookmarks', 'notes']) }) })
      MenuItem({ content: t('backup_part_personal') })
        .onClick(() => { select(() => { this.setScopeDraft(['notes', 'bookmarks', 'covers', 'enhanced', 'books', 'crop', 'chapters', 'banners']) }) })
      MenuItem({ content: t('backup_part_sourceOnly') })
        .onClick(() => { select(() => { this.setScopeDraft(BACKUP_GROUPS[2]) }) })
      MenuItem({ content: t('backup_part_standard') })
        .onClick(() => { select(() => { this.setScopeDraft(STANDARD_PARTS) }) })
    }
  }

  @Builder
  private ScopeIndicator(index: number) {
    Row({ space: ThemeConstants.SPACE_SM }) {
      Text(this.groupSummary(index))
        .fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .rotate({ angle: 90 * this.scopeProgress[index] })
        .fontSize(ThemeConstants.LIST_CHEVRON_SIZE).fontColor([ThemeConstants.TEXT_SECONDARY])
    }
  }

  @Builder
  private ScopeParts(index: number) {
    ForEach(this.visibleGroup(index), (key: string) => {
      ListDivider()
      ConciseListRow({ title: t('backup_part_' + key), showChevron: false,
        subtitle: key === 'credentials' ? t('backup_part_credentials_detail') : '',
        wrapTitle: true, wrapTitleByWord: true, subtitleMaxLines: 4,
        selectionChecked: this.scopeDraft.includes(key),
        action: () => { this.toggleScopeKey(key) } })
    }, (key: string): string => key)
  }

  @Builder
  private ScopeGroup(index: number) {
    GroupedListSection() {
      ConciseListRow({ title: t('backup_part_' + this.scopeTitles[index]), showChevron: false,
        suffixBuilderParam: () => { this.ScopeIndicator(index) },
        action: () => { this.toggleScopeGroup(index) } })
      if (this.expandedGroup === index || this.scopeProgress[index] > 0) {
        // Small finite groups use their full measured height even after settling.
        ListDisclosureContent({ progress: this.scopeProgress[index], heightBudget: Number.MAX_VALUE,
          content: () => { this.ScopeParts(index) } })
          .width('100%')
          .clip(true)
          .hitTestBehavior(this.scopeProgress[index] === 1 && this.expandedGroup === index ?
            HitTestMode.Default : HitTestMode.None)
          .accessibilityLevel(this.expandedGroup === index && this.scopeProgress[index] === 1 ?
            'auto' : 'no-hide-descendants')
      }
    }
  }

  @Builder
  private ScopeSheet() {
    KomaModalScaffold({
      title: t('backup_scope_' + this.editingScope),
      confirmLabel: t(this.editingScope === 'default' ? 'common_save' : 'common_confirm'),
      confirmEnabled: this.scopeDraft.some((key: string): boolean => key !== 'credentials' || this.editingScope === 'restore' || (this.editingScope === 'save' && this.encryptBackup)),
      onClose: () => { this.scopeSheetShown = false },
      onConfirm: () => { this.confirmScope() },
    }) {
      ListItem() {
        Column({ space: ThemeConstants.SPACE_SM }) {
          Text(t('backup_scope_hint_' + this.editingScope))
            .fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY).width('100%')
          Row() {
            Text(tf('backup_scope_number', this.scopeKeys().filter((key: string): boolean =>
              this.scopeDraft.includes(key)).length))
              .fontSize(ThemeConstants.FONT_SIZE_BODY).fontColor(ThemeConstants.TEXT_PRIMARY).layoutWeight(1)
            if (this.editingScope !== 'restore') {
              KomaActionButton({ label: t('backup_scope_quick'), kind: 'ghost', compact: true,
                action: () => { this.scopeMenuShown = true } })
                .bindMenu(this.scopeMenuShown, this.ScopeMenu((action: () => void): void => {
                  this.scopeMenuShown = false
                  action()
                }), komaMenuOptions({ onDisappear: () => { this.scopeMenuShown = false } }))
            }
            KomaActionButton({ label: t(this.scopeDraft.length ? 'backup_part_clear' : 'backup_part_all'),
              kind: 'ghost', compact: true, action: () => { this.scopeDraft = this.scopeDraft.length ? [] : this.scopeKeys() } })
          }.width('100%')
        }.padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM })
      }
      ForEach(this.scopeTitles, (name: string, index: number) => {
        if (this.visibleGroup(index).length > 0) {
          ListItem() { this.ScopeGroup(index) }
        }
      }, (name: string): string => name)
    }
  }

  @Builder
  private RestorePassphraseCard() {
    GroupedListSection({ inset: ThemeConstants.SPACE_LG }) {
      KomaFormTextField({
        dialogFocus: this.restoreFocus, label: t('backup_decrypt_passphrase_label'), value: this.importPassphrase,
        isPassword: true, change: (value: string) => { if (!this.busy) this.importPassphrase = value },
      })
    }
  }

  @Builder
  private RestorePreviewContent() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      if (this.selectedMihonBackup !== undefined) this.MihonPreview(this.selectedMihonBackup.summary)
      if (this.selectedBackupPreview !== undefined) {
        this.SelectedPreviewCard({ preview: this.selectedBackupPreview })
      }
      if (this.selectedEncryptedBackupPayload.length > 0) {
        this.RestorePassphraseCard()
      } else if (this.selectedBackupPreview !== undefined && this.selectedMihonBackup === undefined) {
        this.ScopeRow('restore')
      }
    }.width('100%').clip(true)
  }

  @Builder
  private MihonPreview(summary: MihonImportSummary) {
    Column({ space: ThemeConstants.SPACE_SM }) {
      this.PreviewRow({ label: t('mihon_import_works'), value: summary.works.toString() })
      this.PreviewRow({ label: t('backup_preview_library_items'), value: summary.favorites.toString() })
      this.PreviewRow({ label: t('backup_preview_categories'), value: summary.categories.toString() })
      this.PreviewRow({ label: t('mihon_import_chapters'), value: summary.chapters.toString() })
      this.PreviewRow({ label: t('mihon_import_history'), value: summary.history.toString() })
      this.PreviewRow({ label: t('backup_preview_tracker_mappings'), value: summary.tracking.toString() })
      Text(t('mihon_import_merge_note')).fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY)
    }.width('100%').padding(ThemeConstants.SPACE_MD)
  }

  @Builder
  private RestorePreviewDialog() {
    CustomContentDialogV2({
      primaryTitle: t(this.selectedMihonBackup === undefined ? 'backup_restore_preview' : 'mihon_import_title'),
      secondaryTitle: this.selectedBackupName,
      contentBuilder: () => { this.RestorePreviewDialogContent() },
    })
  }

  @Builder
  private RestorePreviewDialogContent() {
    Flex({ direction: FlexDirection.Column }) {
      Scroll() {
        this.RestorePreviewContent()
      }
      .onWillStartDragging((): void => { dismissInputOnDrag(this.getUIContext(), undefined, this.restoreFocus) })
      .width('100%')
      .height('auto')
      .flexShrink(1)
      .edgeEffect(EdgeEffect.None)
      KomaDialogActionRow({
        confirmEnabled: this.selectedMihonBackup !== undefined || this.selectedBackupPayload.length > 0 || this.importPassphrase.length > 0,
        confirmLabel: this.restoreConfirmLabel(),
        cancel: () => { if (!this.busy) void this.closeBackupDialog() },
        confirm: () => {
          if (this.busy) return
          if (this.selectedMihonBackup !== undefined) this.runMihonImport()
          else if (this.selectedEncryptedBackupPayload.length > 0) this.decryptSelectedBackup()
          else this.restoreSelectedBackup()
        },
      }).flexShrink(0)
    }.width('100%').height('auto')
  }

  @Builder
  private AutomaticIntervalMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(BACKUP_AUTOMATIC_INTERVAL_HOUR_OPTIONS, (intervalHours: number) => {
        MenuItem({ content: backupAutomaticIntervalLabel(intervalHours) })
          .onClick(() => {
            select(() => { this.setAutomaticBackupInterval(intervalHours) })
          })
      }, (intervalHours: number) => `${intervalHours}`)
    }
  }

  @Builder
  private AutomaticRetentionMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(BACKUP_AUTOMATIC_RETENTION_COUNT_OPTIONS, (retentionCount: number) => {
        MenuItem({ content: backupAutomaticRetentionLabel(retentionCount) })
          .onClick(() => {
            select(() => { this.setAutomaticBackupRetention(retentionCount) })
          })
      }, (retentionCount: number) => `${retentionCount}`)
    }
  }

  @Builder
  private AutomaticDirectoryMenu(select: (action: () => void) => void) {
    Menu() {
      MenuItem({ content: t('backup_auto_directory_local') })
        .onClick(() => { select(() => { if (!this.busy) this.saveAutomaticPreferences({ directoryUri: '' }) }) })
      MenuItem({ content: t('backup_auto_directory_choose') })
        .onClick(() => { select(() => { this.selectAutomaticDirectory() }) })
    }
  }

  @Builder
  private AutomaticCloudBackupRow(locked: boolean) {
    ConciseListRow({ title: t('backup_auto_cloud_title'), leadingIcon: $r('sys.symbol.cloud'),
      subtitle: locked && this.autoPreferences.cloudEnabled === true ? t('backup_auto_cloud_paused') : '',
      showVipBadge: this.membership.shouldShowVipBadges(), showChevron: false, hasSwitch: true,
      checked: !locked && this.autoPreferences.cloudEnabled === true,
      switchReadOnly: locked,
      action: locked ? () => { this.showToast(t('membership_pro_required')) } : undefined,
      switchAction: (enabled: boolean): void => {
        if (!this.membership.hasProAccess()) this.showToast(t('membership_pro_required'))
        else if (!this.busy && (this.automaticPreferencesPending > 0 || enabled !== (this.autoPreferences.cloudEnabled === true))) {
          this.saveAutomaticPreferences({ cloudEnabled: enabled })
        }
      } })
  }

  @Builder
  private PreferenceLoadRow(state: BackupPreferenceLoadState, retry: () => void) {
    if (state === 'failed') {
      ConciseListRow({ title: t('common_load_failed'), trailingText: t('common_retry'),
        showChevron: false, action: retry })
    } else {
      ConciseListRow({ title: t('common_loading'), showChevron: false })
    }
  }

  @Builder
  private AutomaticBackupControls() {
    GroupedListSection() {
      ConciseListRow({
        title: t('backup_auto_enabled_title'), leadingIcon: $r('sys.symbol.arrow_counterclockwise_clock'),
        hasSwitch: true, checked: this.autoPreferences.enabled, showChevron: false,
        switchAction: (value: boolean) => { this.setAutomaticBackupEnabled(value) },
      })
      ListDivider()
      if (this.contentPreferencesState === 'ready') {
        ConciseListRow({ title: t('backup_scope_default'), leadingIcon: $r('sys.symbol.book'),
          subtitle: this.scopeSummary(backupParts(this.contentPreferences)),
          isEnabled: !this.contentPreferencesSaving, action: () => { void this.editScope('default') } })
      } else {
        this.PreferenceLoadRow(this.contentPreferencesState, () => { this.loadContentPreferences() })
      }
      if (!this.autoPreferences.enabled) {
        ListDivider()
        ConciseListRow({
          title: t('backup_auto_options'), leadingIcon: $r('sys.symbol.gearshape'),
          trailingText: t(this.showAutomaticOptions ? 'common_collapse' : 'common_expand'),
          showChevron: false,
          action: () => { this.showAutomaticOptions = !this.showAutomaticOptions },
        })
      }
      if (this.showAutomaticOptions || this.autoPreferences.enabled) {
        ListDivider()
        ConciseListRow({ title: t('backup_auto_directory'), leadingIcon: $r('sys.symbol.folder'),
          trailingText: this.autoPreferences.directoryUri ? decodeURIComponent(this.autoPreferences.directoryUri.split('/').pop() ?? '') : t('backup_auto_directory_local'),
          trailingDropdown: true, dropdownMenuEnabled: true,
          dropdownMenuBuilder: (select: (action: () => void) => void) => { this.AutomaticDirectoryMenu(select) } })
        ListDivider()
        this.AutomaticCloudBackupRow(!this.membership.hasProAccess())
        ListDivider()
        ConciseListRow({ title: t('backup_auto_background'), subtitle: t('backup_auto_enabled_detail'), leadingIcon: $r('sys.symbol.arrow_clockwise'), hasSwitch: true,
          checked: this.autoPreferences.backgroundEnabled === true, showChevron: false,
          switchAction: (enabled: boolean) => {
            if (!this.busy && (this.automaticPreferencesPending > 0 || enabled !== (this.autoPreferences.backgroundEnabled === true))) {
              this.saveAutomaticPreferences({ backgroundEnabled: enabled })
            }
          } })
        ListDivider()
        ConciseListRow({
          title: t('backup_auto_interval_label'), leadingIcon: $r('sys.symbol.clock'),
          trailingText: backupAutomaticIntervalLabel(this.autoPreferences.intervalHours),
          trailingDropdown: true, dropdownMenuEnabled: true,
          dropdownMenuBuilder: (select: (action: () => void) => void) => { this.AutomaticIntervalMenu(select) },
        })
        ListDivider()
        ConciseListRow({
          title: t('backup_auto_retention_label'), leadingIcon: $r('sys.symbol.list_number'),
          trailingText: backupAutomaticRetentionLabel(this.autoPreferences.retentionCount),
          trailingDropdown: true, dropdownMenuEnabled: true,
          dropdownMenuBuilder: (select: (action: () => void) => void) => { this.AutomaticRetentionMenu(select) },
        })
        ListDivider()
        ConciseListRow({
          title: t('backup_auto_last_run_label'), leadingIcon: $r('sys.symbol.checkmark_circle'), trailingText: backupAutomaticLastRunText(this.autoPreferences),
          trailingMaxLines: 2, showChevron: false,
        })
        if (this.autoPreferences.lastFailureCode.length > 0) {
          ListDivider()
          ConciseListRow({
            title: t('backup_auto_last_failure_label'), leadingIcon: $r('sys.symbol.exclamationmark_circle'), trailingText: backupAutomaticLastFailureText(this.autoPreferences),
            trailingMaxLines: 2, showChevron: false,
          })
        }
      }
      ListDivider()
      ConciseListRow({ title: t('backup_auto_encryption'), leadingIcon: $r('sys.symbol.lock'),
        trailingText: this.automaticEncryptionConfigured === undefined ? '' :
          t(this.automaticEncryptionConfigured ? 'common_on' : 'common_off'),
        action: () => { this.openAutomaticEncryptionDialog() } })
      ListDivider()
      ConciseListRow({ title: t('backup_auto_run_now_action'), leadingIcon: $r('sys.symbol.play_circle'), subtitle: t('backup_auto_run_now_detail'), showChevron: false,
        isEnabled: this.automaticPreferencesPending === 0 && !this.contentPreferencesSaving,
        action: () => { this.runAutomaticBackupNow() } })
    }
  }

  @Builder
  private AutomaticBackupCard() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      SectionHeader({ title: t('backup_auto_heading') })
      // The native switch may report its mounted value through onChange.
      // Mount it with the saved value so neither a false frame nor a save can result from hydration.
      if (this.automaticPreferencesState === 'ready') {
        this.AutomaticBackupControls()
      } else {
        GroupedListSection() {
          this.PreferenceLoadRow(this.automaticPreferencesState, () => { this.loadAutomaticPreferences() })
        }
      }
    }
    .width('100%')
  }

  @Builder
  private LocalBackupActionMenu(record: BackupLocalFileRecord) {
    Menu() {
      MenuItem({ content: t('backup_export_copy') })
        .onClick(() => {
          this.localFileActionMenuKey = ''
          if (record.preview.encrypted) this.exportBackupFile(record.fileName)
          else this.openSaveDialog(record.fileName)
        })
      MenuItem({ content: t('backup_local_rename_action') })
        .onClick(() => {
          this.localFileActionMenuKey = ''
          this.startRenameLocalBackup(record)
        })
      MenuItem({ content: t('backup_local_delete_action') })
        .contentFontColor(ThemeConstants.DANGER)
        .onClick(() => {
          this.localFileActionMenuKey = ''
          this.confirmDeleteLocalBackup(record)
        })
    }
  }

  @Builder
  private LocalBackupMoreButton(record: BackupLocalFileRecord) {
    KomaIconButton({
      icon: $r('sys.symbol.ellipsis_circle'), kind: 'ghost',
      controlSize: ThemeConstants.TOUCH_TARGET_SM,
      iconSize: ThemeConstants.FONT_SIZE_H3,
      accentColor: ThemeConstants.TEXT_SECONDARY,
      action: () => { if (!this.busy) this.localFileActionMenuKey = record.fileName },
    })
      .accessibilityText(t('common_more_actions'))
      .bindMenu(this.localFileActionMenuKey === record.fileName, this.LocalBackupActionMenu(record), komaMenuOptions({
        placement: Placement.BottomRight,
        onDisappear: () => {
          if (this.localFileActionMenuKey === record.fileName) this.localFileActionMenuKey = ''
        },
      }))
  }

  @Builder
  private LocalBackupRow(record: BackupLocalFileRecord) {
    if (this.editingLocalBackupFileName === record.fileName) {
      Column({ space: ThemeConstants.SPACE_MD }) {
        KomaFormTextField({
          label: t('backup_local_rename_label'), value: this.editingLocalBackupName,
          change: (value: string) => { this.editingLocalBackupName = value },
        })
        Row({ space: ThemeConstants.SPACE_MD }) {
          KomaActionButton({ label: t('common_confirm'), kind: 'primary', fill: true,
            controlHeight: ThemeConstants.ACTION_CHIP_HEIGHT,
            isEnabled: this.editingLocalBackupName.trim().length > 0,
            action: () => { this.persistRenameLocalBackup() } })
          KomaActionButton({ label: t('common_cancel'), kind: 'secondary', fill: true,
            controlHeight: ThemeConstants.ACTION_CHIP_HEIGHT,
            action: () => { if (!this.busy) this.cancelRenameLocalBackup() } })
        }
        .width('100%')
      }
      .width('100%').padding(ThemeConstants.SPACE_LG)
    } else {
      ConciseListRow({
        title: this.backupRecordTitle(record), wrapTitle: true,
        subtitle: backupLocalFileDetailText(record, this.isGeneratedBackupName(record) ? '' :
          this.backupDate(record.preview)) + ' · ' + t(record.preview.encrypted ? 'backup_record_encrypted' : 'backup_record_plain'),
        subtitleMaxLines: 2147483647, showChevron: false,
        action: () => { this.selectLocalBackup(record) },
        suffixBuilderParam: () => { this.LocalBackupMoreButton(record) },
      })
    }
  }

  @Builder
  private LocalBackupsCard() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      SectionHeader({ title: t('backup_local_heading') })
      Text(t('backup_local_records_note'))
        .width('100%').fontSize(ThemeConstants.FONT_SIZE_META)
        .fontColor(ThemeConstants.TEXT_SECONDARY).lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
        .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM })
      GroupedListSection() {
        if (!this.backupState.records?.length) {
          if (this.backupState.failed) {
            this.LocalBackupsRetryRow()
          } else if (this.backupState.records === undefined) {
            ConciseListRow({ title: t('common_loading'), showChevron: false })
          } else {
            ConciseListRow({ title: t('backup_local_empty'), showChevron: false })
          }
        } else {
          ForEach(this.backupState.records ?? [], (record: BackupLocalFileRecord) => {
            this.LocalBackupRow(record)
            if (record.fileName !== this.lastLocalBackupFileName()) { ListDivider() }
          }, (record: BackupLocalFileRecord) =>
            JSON.stringify([record.fileName, record.sizeBytes, record.preview.exportedAt, record.preview.encrypted]))
        }
      }
      if (this.backupState.failed && (this.backupState.records?.length ?? 0) > 0) {
        this.LocalBackupsRetryRow()
      }
    }
    .width('100%')
  }

  @Builder
  private LocalBackupsRetryRow() {
    ConciseListRow({ title: t('backup_local_load_failed'), trailingText: t('common_retry'), showChevron: false,
      action: () => { this.loadLocalBackups() } })
  }

  @Builder
  private CloudBackupsCard() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      SectionHeader({ title: t('backup_cloud_heading') })
      GroupedListSection() {
        ForEach(this.cloudBackups, (record: BackupCloudRecord) => {
          ConciseListRow({ title: this.backupDateAt(record.exportedAt),
            subtitle: t(record.encrypted ? 'backup_record_encrypted' : 'backup_record_plain') +
              (record.uploaded ? '' : ' · ' + t('backup_cloud_waiting_upload')),
            action: () => {
              this.selectBackupForRestore(() => this.backupService().selectCloudBackup(record.fileName), '', true)
            } })
          ListDivider()
        }, (record: BackupCloudRecord) => record.fileName + (record.uploaded ? ':uploaded' : ':pending'))
        if (this.cloudBackupListState === 'loading') {
          ConciseListRow({ title: t('common_loading'), showChevron: false })
        } else if (this.cloudBackupListState === 'failed') {
          ConciseListRow({ title: t('backup_cloud_unavailable'), trailingText: t('common_retry'), showChevron: false,
            action: () => { this.loadCloudBackups() } })
        } else {
          ConciseListRow({ title: t(this.cloudBackups.length === 0 ? 'backup_cloud_empty' : 'backup_cloud_destination'),
            showChevron: false, suffixBuilderParam: () => { this.CloudBackupsRefreshButton() } })
        }
      }
    }.width('100%')
  }

  @Builder
  private CloudBackupsRefreshButton() {
    KomaIconButton({ icon: $r('sys.symbol.arrow_clockwise'), kind: 'ghost',
      accessibilityLabel: t('backup_cloud_refresh'), controlSize: ThemeConstants.TOUCH_TARGET_SM,
      iconSize: ThemeConstants.FONT_SIZE_H3, accentColor: ThemeConstants.TEXT_SECONDARY,
      action: () => { this.loadCloudBackups() } })
  }

  @Builder
  private PreviewRow(params: BackupPreviewRowParams) {
    // 限制标签宽度，让长值在剩余空间内换行。
    Row({ space: ThemeConstants.SPACE_MD }) {
      Text(params.label)
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
        .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
        .constraintSize({ maxWidth: '48%' })
      Text(params.value)
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor(ThemeConstants.TEXT_PRIMARY)
        .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
        .textAlign(TextAlign.End)
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  private SelectedPreviewCard(params: SelectedBackupPreviewParams) {
    // The restore dialog supplies the surface for this summary.
    GroupedListSection({ inset: ThemeConstants.SPACE_LG, surfaceColor: Color.Transparent }) {
      Column({ space: ThemeConstants.SPACE_MD }) {
        this.PreviewRow({ label: t('backup_preview_exported_at'), value: this.backupDate(params.preview) })
        this.PreviewRow({ label: t('backup_preview_encryption_status'), value: params.preview.encryptionText })
        if (!params.preview.encrypted || params.preview.decrypted) {
          if (this.restoreParts.length === this.availableParts.length &&
            (params.preview.matchedPersonal ?? 0) + (params.preview.skippedPersonal ?? 0) > 0) {
            this.PreviewRow({ label: t('backup_part_matched'), value: String(params.preview.matchedPersonal) })
            this.PreviewRow({ label: t('backup_part_skipped'), value: String(params.preview.skippedPersonal) })
          }
          if (this.restoreParts.includes('shelf')) {
            this.PreviewRow({ label: t('backup_preview_library_items'), value: `${params.preview.libraryItemCount}` })
          }
          if (this.restoreParts.includes('progress')) {
            this.PreviewRow({ label: t('backup_preview_progress'), value: `${params.preview.progressCount}` })
          }
          Text(params.preview.parts || this.selectedRestoreParts() ? this.restorePolicy() : backupImportConflictPolicy())
            .width('100%')
            .fontSize(ThemeConstants.FONT_SIZE_META)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
            .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
        }
        ConciseListRow({ title: t('backup_preview_details'), showChevron: false,
          trailingText: t(this.showPreviewDetails ? 'common_collapse' : 'common_expand'),
          action: () => {
            this.animateBackupDisclosure(() => {
              this.showPreviewDetails = !this.showPreviewDetails
            })
          } })
        if (this.showPreviewDetails) {
          Column({ space: ThemeConstants.SPACE_MD }) {
            this.PreviewRow({ label: t('backup_preview_version'), value: `v${params.preview.schemaVersion}` })
            if (params.preview.encrypted) {
              this.PreviewRow({ label: t('backup_preview_algorithm'), value: params.preview.algorithm })
              this.PreviewRow({ label: t('backup_preview_kdf'), value: params.preview.kdfId })
            }
            if (!params.preview.encrypted || params.preview.decrypted) {
              this.PreviewRow({ label: t('backup_preview_progress_conflicts'), value: `${params.preview.progressConflictCount}` })
              this.PreviewRow({ label: t('backup_preview_progress_additions'), value: `${params.preview.progressAddCount}` })
              this.PreviewRow({ label: t('backup_preview_library_conflicts'), value: `${params.preview.libraryConflictCount}` })
              this.PreviewRow({ label: t('backup_preview_library_additions'), value: `${params.preview.libraryAddCount}` })
              this.PreviewRow({ label: t('backup_preview_current_library_items'), value: `${params.preview.currentLibraryItemCount}` })
              this.PreviewRow({ label: t('backup_preview_current_progress'), value: `${params.preview.currentProgressCount}` })
              this.PreviewRow({ label: t('backup_preview_settings'), value: `${params.preview.settingsCount}` })
              this.PreviewRow({ label: t('backup_preview_categories'), value: `${params.preview.categoryCount}` })
              this.PreviewRow({
                label: t('backup_preview_download_queue'),
                value: params.preview.hasDownloadQueueCount ? `${params.preview.downloadQueueCount}` : t('backup_preview_not_provided'),
              })
              this.PreviewRow({
                label: t('backup_preview_tracker_mappings'),
                value: params.preview.hasTrackerMappingCount ? `${params.preview.trackerMappingCount}` : t('backup_preview_not_provided'),
              })
              this.PreviewRow({ label: t('backup_preview_source_package_metadata'), value: `${params.preview.sourcePackageCount}` })
              this.PreviewRow({ label: t('backup_preview_source_settings'), value: `${params.preview.sourceSettingsCount}` })
            }
          }.width('100%').transition(TransitionEffect.OPACITY)
        }
      }
      .width('100%')
    }
  }

  @Builder
  private StorageNoteCard() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Text(t('backup_file_management_heading'))
        .width('100%')
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontWeight(FontWeight.Medium)
        .fontColor(ThemeConstants.TEXT_PRIMARY)
      Text(backupManagementStorageNote() + '\n' + t('backup_auto_retention_detail'))
        .width('100%')
        .fontSize(ThemeConstants.FONT_SIZE_META)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
        .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
    }
    .width('100%')
    .padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG, top: ThemeConstants.SPACE_LG, bottom: ThemeConstants.SPACE_LG })
    .borderRadius(ThemeConstants.RADIUS_CARD)
    .backgroundColor(this.inModal ? komaModalCardSurface() : ThemeConstants.CARD)
  }

  build() {
    if (this.languageState.effectiveLocale.length >= 0) {
      Column() {
        SecondaryListScaffold({
          scroller: this.backupScroller,
          inModal: this.inModal,
          onListAttach: () => { this.positionBackupSection() },
          listSpace: ThemeConstants.SPACE_LG,
          bottomPadding: ThemeConstants.SPACE_XL,
        }) {
          ForEach(BACKUP_SECTIONS, (section: string) => {
            ListItem() {
              if (section === 'backup-actions') this.BackupActions()
              else if (section === 'device-sync') {
                GroupedListSection() {
                  ConciseListRow({ title: t('device_sync_title'), leadingIcon: $r('sys.symbol.arrow_2_circlepath'),
                    action: (): void => { this.onOpenDeviceSync() } })
                }
              } else if (section === 'backup-files') this.LocalBackupsCard()
              else if (section === 'backup-cloud') this.CloudBackupsCard()
              else if (section === 'backup-automatic') this.AutomaticBackupCard()
              else this.TechnicalDetailsCard()
            }
          }, (section: string): string => section)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.inModal ? Color.Transparent : ThemeConstants.BG_SUB)
      .bindSheet($$this.scopeSheetShown, this.ScopeSheet, komaModalSheetOptions({
        height: SheetSize.LARGE, enableOutsideInteractive: false,
        onDisappear: () => { this.finishScope() },
      }))
    }
  }

  aboutToDisappear(): void {
    this.stopScopeMotion()
    this.active = false
    this.scopeSheetShown = false
    this.updateCloudBackupListRefresh()
    void this.closeBackupLoading()
    if (this.backupDialogShown) void this.closeBackupDialog()
  }

  aboutToAppear(): void {
    this.modalGroupedCards = this.inModal
    this.active = true
    this.backupState = this.backupService().managementState()
    // Mount preference controls with the last saved/read values, never the defaults while a read is pending.
    if (this.backupState.automaticPreferences !== undefined) {
      this.autoPreferences = this.backupState.automaticPreferences
      this.automaticPreferencesState = 'ready'
    }
    if (this.backupState.contentPreferences !== undefined) {
      this.contentPreferences = this.backupState.contentPreferences
      this.contentPreferencesState = 'ready'
    }
    this.showAutomaticOptions = this.searchTarget === 'backup-automatic' || this.searchTarget === 'backup-content'
    this.onRefreshRevision()
    this.updateCloudBackupListRefresh()
  }
}
