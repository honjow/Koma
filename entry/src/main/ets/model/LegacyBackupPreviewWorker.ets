import { readLegacyBackupPreviewJson } from './LegacyBackupPreview'

/** @throws 旧备份读取或预览失败时向备份预览流程传播。 */
@Concurrent
export async function readLegacyBackupPreviewTask(path: string): Promise<string> {
  // TaskPool rejects a pending Promise returned directly from an async @Concurrent worker.
  return await readLegacyBackupPreviewJson(path)
}
