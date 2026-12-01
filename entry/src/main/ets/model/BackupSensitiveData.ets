import { common } from '@kit.AbilityKit'
import { appDeviceSync, WebDavBackupCredentials } from '../deviceSync/DeviceSyncRuntime'
import { KomaTranslationSettings, KomaTranslationSettingsSnapshot } from '../readerTranslation/KomaTranslationSettings'
import { SourcePrivateSessionHost } from '../sourceRuntime/SourcePrivateSessionHost'
import { appSourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { appSourceWebSessionStore, SourceWebBackupSession, sourceSessionStorageIdentity } from '../sourceRuntime/SourceWebSessionStore'
import { RemoteServerBackupCredentials, RemoteServerStore } from './RemoteServerStore'
import { TrackerBackupCredentials, TrackerPreferencesStore } from './TrackerModels'

interface BackupSourceCredential {
  sourceId: string
  sourceVersion: string
  webToken: boolean
  value: string
}

export interface BackupSensitiveData {
  schemaVersion: number
  translation: KomaTranslationSettingsSnapshot
  remoteServers: RemoteServerBackupCredentials
  webDavConnections: WebDavBackupCredentials
  tracker: TrackerBackupCredentials
  sourceCredentials: BackupSourceCredential[]
  sourceWebSessions: SourceWebBackupSession[]
}

/** Only called while creating a new passphrase-encrypted backup. Keep the
 * snapshot in memory until encryption, outside the ordinary backup builder. */
export async function exportBackupSensitiveData(context: common.UIAbilityContext): Promise<BackupSensitiveData> {
  try {
    const sourceCredentials: BackupSourceCredential[] = []
    for (const entry of appSourceRuntimeRegistry.list()) {
      if (entry.importStatus !== 'imported') continue
      const storageIdentity = sourceSessionStorageIdentity(entry)
      const privateValue = await SourcePrivateSessionHost.readBackupValue(entry.sourceId, storageIdentity, false)
      if (privateValue !== undefined) {
        sourceCredentials.push({ sourceId: entry.sourceId, sourceVersion: entry.manifestVersion, webToken: false,
          value: privateValue })
      }
      if (entry.authentication?.webToken !== undefined) {
        const token = await SourcePrivateSessionHost.readBackupValue(entry.sourceId, storageIdentity, true)
        if (token !== undefined) {
          sourceCredentials.push({ sourceId: entry.sourceId, sourceVersion: entry.manifestVersion, webToken: true,
            value: token })
        }
      }
    }
    return {
      schemaVersion: 1,
      translation: await KomaTranslationSettings.load(context),
      remoteServers: await new RemoteServerStore(context).exportBackupCredentials(),
      webDavConnections: await appDeviceSync.exportBackupCredentials(context),
      tracker: await new TrackerPreferencesStore(context).exportBackupCredentials(),
      sourceCredentials,
      sourceWebSessions: appSourceWebSessionStore.exportBackupSessions(),
    }
  } catch (_error) {
    // UI export failures can expose diagnostics. Never forward provider or
    // system errors that could contain a credential, URL or storage alias.
    throw new Error('backup_sensitive_data_unavailable')
  }
}
