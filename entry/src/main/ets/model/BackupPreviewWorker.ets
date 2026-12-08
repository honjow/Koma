import { AnalyzedBackupPreview, analyzeBackupPreview } from './BackupPreviewAnalysis'
import { parseBackupPreviewObject } from './BackupDocumentJson'
import { backupTextFromBytes, readBackupFileText } from './BackupFileFormat'
import { BACKUP_ENCRYPTED_KIND, BACKUP_ENCRYPTED_KIND_V1, BACKUP_ENVELOPE_FAILURE_CODE,
  BackupEncryptedEnvelopeV1, BackupEncryptedPublicPreview, encryptedBackupPublicPreview } from './BackupEncryptionService'
import { projectBackupPreviewJson, readLegacyBackupPreviewJson } from './LegacyBackupPreview'

/** @throws 旧备份读取或预览失败时向备份预览流程传播。 */
@Concurrent
export async function readLegacyBackupPreviewTask(path: string): Promise<string> {
  // TaskPool rejects a pending Promise returned directly from an async @Concurrent worker.
  return await readLegacyBackupPreviewJson(path)
}

@Concurrent
export async function analyzeDecryptedBackupPreviewTask(plaintext: ArrayBuffer): Promise<AnalyzedBackupPreview> {
  const projected = await projectBackupPreviewJson(backupTextFromBytes(plaintext))
  const document = await parseBackupPreviewObject(projected.json, false, true)
  return await analyzeBackupPreview(document, true, false, projected.sourcePackageCount)
}

export interface BackupFilePreviewDetails {
  fingerprint: string
  size: number
  plain?: AnalyzedBackupPreview
  encrypted?: BackupEncryptedPublicPreview
}

/** @throws 备份读取、解码或预览失败时向备份预览流程传播。 */
@Concurrent
export async function analyzeBackupFilePreviewTask(path: string): Promise<BackupFilePreviewDetails> {
  const started = Date.now()
  // Batch native I/O and inflate calls without retaining decoded attachments.
  const scanBlockBytes = 1024 * 1024
  const file = await readBackupFileText(path, projectBackupPreviewJson, scanBlockBytes)
  const analyzedAt = Date.now()
  const document = await parseBackupPreviewObject(file.payload.json, false, true)
  const details: BackupFilePreviewDetails = { fingerprint: file.fingerprint, size: file.size }
  if (document['kind'] === BACKUP_ENCRYPTED_KIND || document['kind'] === BACKUP_ENCRYPTED_KIND_V1) {
    details.encrypted = encryptedBackupPublicPreview(document as Object as BackupEncryptedEnvelopeV1)
  } else {
    if (file.header?.encrypted === true) throw new Error(BACKUP_ENVELOPE_FAILURE_CODE)
    details.plain = await analyzeBackupPreview(document, false, false, file.payload.sourcePackageCount)
  }
  console.info(`[Backup] step=preview_timing scan_ms=${analyzedAt - started} summary_ms=${Date.now() - analyzedAt} projected_chars=${file.payload.json.length}`)
  return details
}
