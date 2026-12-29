import { invalidateCoverEnhancementModel } from './CoverEnhancementPreferences'
import { appMembership } from '../membership/MembershipService'
import { SourceBrowsePreferencesStore } from './SourceBrowsePreferencesStore'
import { ContinuationPreferencesStore } from './ContinuationPreferencesStore'
import { AppearancePreferencesStore } from './AppearancePreferencesStore'
import { APPEARANCE_PREFERENCES_STORE_NAME, AUTO_HIDE_BOTTOM_BAR_KEY, BOTTOM_BAR_DISPLAY_MODE_KEY } from './AppearancePreferenceValues'
import { resolveBottomBarDisplayMode } from './BottomBarDisplayMode'
import { ApplicationSettingsBackup, ApplicationPreferenceBackup, ApplicationSettingValue, PORTABLE_FIELDS,
  APPLICATION_SETTINGS_BACKUP_STORES, checkedApplicationSettingsBackup } from './ApplicationSettingsBackupSchema'
import { LibraryFilterStore } from './LibraryFilterStore'
import { legacyLibraryGridPreferences } from './LibraryGridPreferences'
import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { OfflineDownloadQueueStore } from './OfflineDownloadQueueStore'
import { ensureKomaContentStorageBase, komaRuntimeStorageKey } from './KomaContentStorage'
import { LanguageSettings } from '../i18n/LanguageSettings'
import { restoreReaderRemoteImageCache } from './ReaderPageSourceAdapter'
import { invalidateLibraryAutomationPolicyCache } from './LibraryAutomationPreferencesStore'
import { decodePreferenceRecordMap, migratedBackupPreference, readerManualCropRecords } from './MigratedPreferenceRecords'
import { parseSavedSourceIndexRepositories, serializeSourceIndexRepositories, effectiveSourceIndexRepositories } from '../sourceRuntime/SourceIndexMetadata'
import { loadSourceSubscriptionPreferences, saveSourceSubscriptionPreferences, sourceSubscriptionBackupValues,
  SOURCE_INDEX_PREFERENCES, SOURCE_INDEX_REPOSITORIES, SOURCE_INDEX_URL } from '../sourceRuntime/SourceSubscriptionStorage'

export { ApplicationSettingsBackup, ApplicationPreferenceBackup, ApplicationSettingValue, BackupDownloadPreferences,
  APPLICATION_SETTINGS_BACKUP_STORES, checkedApplicationSettingsBackup, countApplicationSettings } from './ApplicationSettingsBackupSchema'

/** @throws 设置读取或校验失败时向备份流程传播，不生成不完整的设置快照。 */
export async function exportApplicationSettings(context: common.UIAbilityContext): Promise<ApplicationSettingsBackup> {
  const snapshots: ApplicationPreferenceBackup[] = []
  for (let index = 0; index < APPLICATION_SETTINGS_BACKUP_STORES.length; index += 1) {
    const name = APPLICATION_SETTINGS_BACKUP_STORES[index]
    const values: Record<string, ApplicationSettingValue> = {}
    const fields = PORTABLE_FIELDS[name]
    if (name === SOURCE_INDEX_PREFERENCES) {
      const snapshot = await loadSourceSubscriptionPreferences(context)
      if (snapshot.url !== undefined) values[SOURCE_INDEX_URL] = snapshot.url
      const repositories = effectiveSourceIndexRepositories(snapshot.repositories ?? [], snapshot.url ?? '')
      if (snapshot.repositories !== undefined || repositories.length > 0) {
        values[SOURCE_INDEX_REPOSITORIES] = serializeSourceIndexRepositories(repositories)
      }
    } else {
      const store = await preferences.getPreferences(context, name)
      const all = await store.getAll() as Record<string, ApplicationSettingValue>
      for (const key of fields) {
        const migrated = migratedBackupPreference(name, key)
        const item = migrated === undefined ? all[key] : await migrated.readBackupValue(context)
        if (item !== undefined) values[key] = item
      }
      if (name === 'koma_library_filter_preferences' && values['library.gridSpacing'] === undefined) {
        // Export can precede startup migration. Preserve the old visual choice
        // in the portable copy without mutating the exporting device.
        const grid = legacyLibraryGridPreferences(values['library.listDensity'] as string,
          values['library.gridColumnWidth'] as number)
        values['library.gridSpacing'] = grid.gridSpacing
        if (grid.gridColumnWidth > 0) values['library.gridColumnWidth'] = grid.gridColumnWidth
      }
    }
    // Copy before later Preferences.put calls can mutate a cached object.
    snapshots.push({ name, values: JSON.parse(JSON.stringify(values)) as Record<string, ApplicationSettingValue>,
      clearedKeys: fields.filter((key: string): boolean => values[key] === undefined) })
  }
  const storageBase = await ensureKomaContentStorageBase(context)
  const download = new OfflineDownloadQueueStore(storageBase, komaRuntimeStorageKey(context)).loadPreferences()
  const result: ApplicationSettingsBackup = {
    schemaVersion: 2,
    preferences: snapshots,
    downloadPreferences: { foregroundConcurrencyLimit: download.foregroundConcurrencyLimit, wifiOnly: download.wifiOnly },
  }
  checkedApplicationSettingsBackup(result)
  return result
}

/** @throws 校验或写入失败时向备份恢复流程传播，由检查点回滚已写入的状态。 */
export async function importApplicationSettings(
  context: common.UIAbilityContext, value: ApplicationSettingsBackup | undefined,
): Promise<void> {
  const document = checkedApplicationSettingsBackup(value)
  if (document === undefined) return // Older backups do not reset newly covered settings.
  if (!BackupRestoreActivity.isRestoring()) throw new Error('backup_restore_not_active')
  for (let index = 0; index < document.preferences.length; index += 1) {
    const snapshot = document.preferences[index]
    if (snapshot.name === SOURCE_INDEX_PREFERENCES) {
      const url = snapshot.values[SOURCE_INDEX_URL]
      const repositories = snapshot.values[SOURCE_INDEX_REPOSITORIES]
      await saveSourceSubscriptionPreferences(context, sourceSubscriptionBackupValues(url, repositories),
        url !== undefined || snapshot.clearedKeys?.includes(SOURCE_INDEX_URL) === true,
        repositories !== undefined || snapshot.clearedKeys?.includes(SOURCE_INDEX_REPOSITORIES) === true)
      continue
    }
    const store = await preferences.getPreferences(context, snapshot.name)
    const values: Record<string, ApplicationSettingValue> = {}
    for (const key of Object.keys(snapshot.values)) values[key] = snapshot.values[key]
    let clearedKeys = snapshot.clearedKeys ?? []
    if (snapshot.name === APPEARANCE_PREFERENCES_STORE_NAME && values[BOTTOM_BAR_DISPLAY_MODE_KEY] === undefined &&
      !clearedKeys.includes(BOTTOM_BAR_DISPLAY_MODE_KEY) &&
      (values[AUTO_HIDE_BOTTOM_BAR_KEY] !== undefined || clearedKeys.includes(AUTO_HIDE_BOTTOM_BAR_KEY))) {
      // A backup written with the old switch still owns the setting it
      // explicitly supplied or cleared, even if this device has since upgraded.
      values[BOTTOM_BAR_DISPLAY_MODE_KEY] = resolveBottomBarDisplayMode('', values[AUTO_HIDE_BOTTOM_BAR_KEY] ?? '')
    }
    if (snapshot.name === 'koma_library_filter_preferences') {
      if (clearedKeys.includes('library.gridSpacing')) {
        // Explicitly resetting the new choice means standard, not "legacy".
        values['library.gridSpacing'] = 'standard'
        clearedKeys = clearedKeys.filter((key: string): boolean => key !== 'library.gridSpacing')
      } else if (values['library.gridSpacing'] === undefined &&
        (values['library.listDensity'] !== undefined || clearedKeys.includes('library.listDensity'))) {
        // Old backups carry the combined list/grid choice. A missing width
        // preserves a local explicit width; an explicit old reset may be seeded.
        const width = values['library.gridColumnWidth'] ?? (clearedKeys.includes('library.gridColumnWidth') ? 0 :
          await store.get('library.gridColumnWidth', 0))
        const grid = legacyLibraryGridPreferences(values['library.listDensity'] as string, width as number)
        values['library.gridSpacing'] = grid.gridSpacing
        if (grid.gridColumnWidth > 0) {
          values['library.gridColumnWidth'] = grid.gridColumnWidth
          clearedKeys = clearedKeys.filter((key: string): boolean => key !== 'library.gridColumnWidth')
        }
      }
    }
    // A missing v1 field cannot distinguish an old writer from an intentional
    // reset. Preserve it; only v2's explicit clearedKeys authorize deletion.
    const keys = Object.keys(values)
    for (const key of keys) {
      const migrated = migratedBackupPreference(snapshot.name, key)
      if (migrated === undefined) await store.put(key, values[key])
      else await migrated.restoreBackupValue(context, values[key])
    }
    for (const key of clearedKeys) {
      const migrated = migratedBackupPreference(snapshot.name, key)
      if (migrated === undefined) await store.delete(key)
      else await migrated.restoreBackupValue(context, undefined)
    }
    await store.flush()
  }
  if (document.downloadPreferences !== undefined) {
    const storageBase = await ensureKomaContentStorageBase(context)
    const store = new OfflineDownloadQueueStore(storageBase, komaRuntimeStorageKey(context))
    const current = store.loadPreferences()
    current.foregroundConcurrencyLimit = document.downloadPreferences.foregroundConcurrencyLimit
    current.wifiOnly = document.downloadPreferences.wifiOnly
    store.savePreferencesForBackupRestore(current)
  }
}

// Publish only after the durable restore has committed (or rollback has finished).
// In particular, a pending restore must not authorize cache eviction.
export async function reloadApplicationSettingsRuntime(context: common.UIAbilityContext): Promise<void> {
  invalidateCoverEnhancementModel()
  await appMembership.loadVipBadgePreference(context)
  await LanguageSettings.restore(context)
  await new AppearancePreferencesStore(context).load()
  await new SourceBrowsePreferencesStore(context).load()
  await new ContinuationPreferencesStore(context).load()
  await new LibraryFilterStore(context).load()
  invalidateLibraryAutomationPolicyCache()
  await restoreReaderRemoteImageCache(context)
}
