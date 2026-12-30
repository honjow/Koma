import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { DiagnosticsRedactor } from '../diagnostics/DiagnosticsRedactor'
import { BackupUndo } from './BackupUndo'
import type { SuwayomiBackupIds } from './BackupSelection'
import { ChapterOrderSettings, ChapterOrderBinding } from '../readerTranslation/services/ChapterOrderSettings'
import { TextAiPreferences, TextAiSettings, textBinding } from '../readerTranslation/services/TextAiSettings'
import { common } from '@kit.AbilityKit'
import { appDeviceSync, WebDavBackupCredentials } from '../deviceSync/DeviceSyncRuntime'
import { KomaTranslationSettings, KomaTranslationSettingsSnapshot } from '../readerTranslation/KomaTranslationSettings'
import { SourcePrivateSessionHost } from '../sourceRuntime/SourcePrivateSessionHost'
import { sha256Hex } from '../Sha256'
import { appSourceRuntimeRegistry, PreparedSourcePackageRestore } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { appSourceWebSessionStore, SourceWebBackupSession, sourceSessionStorageIdentity } from '../sourceRuntime/SourceWebSessionStore'
import { RemoteServerBackupCredentials, RemoteServerStore } from './RemoteServerStore'
import { TrackerBackupCredentials, TrackerPreferencesStore } from './TrackerModels'

interface BackupSourceCredential {
  sourceId: string
  sourceVersion: string
  storageIdentity?: string
  webToken: boolean
  value: string
}

interface BackupPackageIdentity {
  sourceId: string
  storageIdentity: string
  wasmHash: string
}

export interface BackupSensitiveData {
  schemaVersion: number
  translation: KomaTranslationSettingsSnapshot
  remoteServers: RemoteServerBackupCredentials
  webDavConnections: WebDavBackupCredentials
  tracker: TrackerBackupCredentials
  packageIdentities?: BackupPackageIdentity[]
  sourceCredentials: BackupSourceCredential[]
  sourceWebSessions: SourceWebBackupSession[]
}

/** Only called while creating a new passphrase-encrypted backup. Keep the
 * snapshot in memory until encryption, outside the ordinary backup builder. */
export async function exportBackupSensitiveData(context: common.Context): Promise<BackupSensitiveData> {
  try {
    const packageIdentities: BackupPackageIdentity[] = []
    const sourceWebSessions = appSourceWebSessionStore.exportBackupSessions()
    const sourceCredentials: BackupSourceCredential[] = []
    for (const entry of appSourceRuntimeRegistry.list()) {
      if (entry.importStatus !== 'imported') continue
      const storageIdentity = sourceSessionStorageIdentity(entry)
      const before = sourceCredentials.length
      const privateValue = await SourcePrivateSessionHost.readBackupValue(entry.sourceId, storageIdentity, false)
      if (privateValue !== undefined) {
        sourceCredentials.push({ sourceId: entry.sourceId, sourceVersion: entry.manifestVersion, storageIdentity, webToken: false,
          value: privateValue })
      }
      if (entry.authentication?.webToken !== undefined) {
        const token = await SourcePrivateSessionHost.readBackupValue(entry.sourceId, storageIdentity, true)
        if (token !== undefined) {
          sourceCredentials.push({ sourceId: entry.sourceId, sourceVersion: entry.manifestVersion, storageIdentity, webToken: true,
            value: token })
        }
      }
      if (entry.wasmBytes?.length && (sourceCredentials.length !== before ||
        sourceWebSessions.some((row: SourceWebBackupSession): boolean => row.sourceId === entry.sourceId))) {
        packageIdentities.push({ sourceId: entry.sourceId, storageIdentity, wasmHash: sha256Hex(entry.wasmBytes) })
      }
    }
    return {
      schemaVersion: 1,
      translation: await KomaTranslationSettings.load(context, true),
      remoteServers: await new RemoteServerStore(context).exportBackupCredentials(),
      webDavConnections: await appDeviceSync.exportBackupCredentials(context),
      tracker: await new TrackerPreferencesStore(context).exportBackupCredentials(),
      sourceCredentials,
      sourceWebSessions,
      packageIdentities: packageIdentities.length ? packageIdentities : undefined,
    }
  } catch (_error) {
    // UI export failures can expose diagnostics. Never forward provider or
    // system errors that could contain a credential, URL or storage alias.
    throw new Error('backup_sensitive_data_unavailable')
  }
}

export interface BackupAiConfiguration {
  translation: KomaTranslationSettingsSnapshot
  textAi: TextAiPreferences
  chapterOrder: ChapterOrderBinding
}

// API keys can also have been pasted into a URL's userinfo or query.
function publicEndpoint(value: string): string {
  const address = value.split(/[?#]/)[0]
  return address.replace(/^([A-Za-z][\w+.-]*:\/\/)?[^/]*@/, '$1')
}

/** @throws 校验或存储操作失败时中止备份事务。 */
export async function exportAiConfiguration(context: common.Context): Promise<BackupAiConfiguration> {
  const translation = await KomaTranslationSettings.load(context, true)
  for (const source of translation.llmSources) {
    source.profile.baseUrl = publicEndpoint(source.profile.baseUrl)
    source.apiKey = ''
    source.codexTokens = ''
    source.profile.accountIdentityHash = ''
  }
  for (const config of [translation, ...translation.otherConfigurations]) {
    config.apiBaseUrl = publicEndpoint(config.apiBaseUrl)
    config.koharuUrl = publicEndpoint(config.koharuUrl)
    config.sidecarUrl = publicEndpoint(config.sidecarUrl)
    config.apiKey = ''
    config.toriiApiKey = ''
    config.sidecarPassword = ''
    config.koharuToken = ''
  }
  // Rebuild typed allowlists, never forward an untrusted settings object.
  const text = TextAiSettings.load(context)
  const chapter = ChapterOrderSettings.load(context)
  return { translation: KomaTranslationSettings.checkedBackup(translation, true),
    textAi: text, chapterOrder: chapter }
}

/** @throws 读取、校验或写入失败时向恢复事务传播，统一回滚。 */
export function restoreAiBindings(context: common.Context, data: BackupAiConfiguration): void {
  KomaTranslationSettings.checkedBackup(data.translation, true)
  const text = data.textAi
  const chapter = data.chapterOrder
  if (!['app', 'zh-Hans', 'zh-Hant', 'en', 'ja'].includes(text.targetLanguage) ||
    !['synopsis_and_tags', 'synopsis_only'].includes(text.detailTranslateScope) ||
    (chapter.useDefaultTextModel !== undefined && typeof chapter.useDefaultTextModel !== 'boolean')) {
    throw new Error('backup_content_invalid')
  }
  for (const item of [text, chapter]) {
    const clean = textBinding(item)
    if (clean.sourceRevision !== item.sourceRevision || clean.reasoningEffort !== item.reasoningEffort ||
      (item.routeHint !== undefined && !clean.routeHint) || JSON.stringify(item).length > 8192) {
      throw new Error('backup_content_invalid')
    }
  }
  const binding = ChapterOrderSettings.fromText(chapter)
  binding.useDefaultTextModel = chapter.useDefaultTextModel
  TextAiSettings.save(context, text)
  ChapterOrderSettings.save(context, binding)
}

export async function restoreBackupSensitiveData(context: common.Context, data: BackupSensitiveData,
  undo: BackupUndo, ids?: SuwayomiBackupIds, packages?: PreparedSourcePackageRestore): Promise<void> {
  let stage = 'schema'
  try {
    if (!data || data.schemaVersion !== 1) throw new Error('backup_content_invalid')
    stage = 'package_identities'
    const relocated = new Map<string, string>()
    if (packages && data.packageIdentities !== undefined) {
      if (!Array.isArray(data.packageIdentities)) throw new Error('backup_content_invalid')
      for (const item of data.packageIdentities) {
        if (!item || typeof item.sourceId !== 'string' || typeof item.storageIdentity !== 'string' ||
          !item.storageIdentity || !/^[0-9a-f]{64}$/.test(item.wasmHash) || relocated.has(item.sourceId)) {
          throw new Error('backup_content_invalid')
        }
        if (packages.matchesBackupPackage(item.sourceId, item.wasmHash)) relocated.set(item.sourceId, item.storageIdentity)
      }
    }
    stage = 'translation'
    if (data.translation !== undefined) await KomaTranslationSettings.restoreFromBackup(context, data.translation, undo)
    stage = 'remote_servers'
    if (data.remoteServers !== undefined) {
      if (!data.remoteServers || Array.isArray(data.remoteServers) || typeof data.remoteServers !== 'object') {
        throw new Error('backup_content_invalid')
      }
      await new RemoteServerStore(context).importBackupCredentials(data.remoteServers, undo, ids)
    }
    stage = 'webdav_connections'
    if (data.webDavConnections !== undefined) await appDeviceSync.restoreBackupCredentials(context, data.webDavConnections, undo)
    stage = 'tracker'
    if (data.tracker !== undefined) await new TrackerPreferencesStore(context).importBackupCredentials(data.tracker, undo)
    stage = 'source_credentials'
    if (data.sourceCredentials !== undefined && !Array.isArray(data.sourceCredentials)) throw new Error('backup_content_invalid')
    const seen = new Set<string>()
    for (const item of data.sourceCredentials ?? []) {
      if (!item) throw new Error('backup_content_invalid')
      const key = JSON.stringify([item.sourceId, item.webToken])
      if (!item.sourceId || typeof item.sourceId !== 'string' || typeof item.sourceVersion !== 'string' ||
        typeof item.webToken !== 'boolean' || !item.value || typeof item.value !== 'string' ||
        (item.storageIdentity !== undefined && typeof item.storageIdentity !== 'string') || seen.has(key)) {
        throw new Error('backup_content_invalid')
      }
      seen.add(key)
      const entry = appSourceRuntimeRegistry.lookup(item.sourceId).entry
      if (!entry || entry.importStatus !== 'imported' || (item.webToken && !entry.authentication?.webToken)) continue
      const identity = sourceSessionStorageIdentity(entry)
      // Legacy rows cannot identify a local install by version alone. Only
      // the package from this same authenticated file can claim them.
      if (item.storageIdentity === undefined ?
        (!packages?.matchesBackupPackage(item.sourceId) || item.sourceVersion !== entry.manifestVersion) :
        (item.storageIdentity !== identity && relocated.get(item.sourceId) !== item.storageIdentity)) continue
      const previous = await SourcePrivateSessionHost.readBackupValue(item.sourceId, identity, item.webToken)
      undo.add((): Promise<void> => SourcePrivateSessionHost.restoreBackupValue(item.sourceId, identity, item.webToken, previous))
      await SourcePrivateSessionHost.restoreBackupValue(item.sourceId, identity, item.webToken, item.value)
    }
    stage = 'source_web_sessions'
    if (data.sourceWebSessions !== undefined) {
      if (!Array.isArray(data.sourceWebSessions)) throw new Error('backup_content_invalid')
      if (data.sourceWebSessions.some((row: SourceWebBackupSession): boolean => !row ||
        typeof row.sourceId !== 'string' || (row.storageIdentity !== undefined && typeof row.storageIdentity !== 'string'))) {
        throw new Error('backup_content_invalid')
      }
      const rows = data.sourceWebSessions.filter((row: SourceWebBackupSession): boolean =>
        row.storageIdentity !== undefined || packages?.matchesBackupPackage(row.sourceId) === true)
      appSourceWebSessionStore.restoreBackupSessions(rows, undo, relocated)
    }
  } catch (error) {
    const detail = DiagnosticsRedactor.credentialDetail(error as Error)
    DiagnosticLogger.warn('backup_sensitive', 'restore_failed', 'stage=' + stage + ' detail=' + detail)
    throw new Error('backup_credential_write_failed:' + stage + ':' + detail)
  }
}
