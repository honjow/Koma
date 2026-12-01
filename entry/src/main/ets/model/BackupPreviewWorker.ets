import { buffer } from '@kit.ArkTS'
import { AnalyzedBackupPreview, analyzeBackupPreview } from './BackupPreviewAnalysis'
import { parseBackupDocumentJson } from './BackupDocumentJson'
import { readLegacyBackupPreviewJson } from './LegacyBackupPreview'

@Concurrent
export async function readLegacyBackupPreviewTask(path: string): Promise<string> {
  // TaskPool rejects a pending Promise returned directly from an async @Concurrent worker.
  return await readLegacyBackupPreviewJson(path)
}

@Concurrent
export async function analyzeDecryptedBackupPreviewTask(plaintext: ArrayBuffer): Promise<AnalyzedBackupPreview> {
  const json = buffer.from(plaintext).toString('utf-8')
  const document = await parseBackupDocumentJson(json, false, true)
  return await analyzeBackupPreview(document, true)
}
