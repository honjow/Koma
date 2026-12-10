import { common } from '@kit.AbilityKit'
import { buffer, taskpool } from '@kit.ArkTS'
import { fileIo as fs, fileUri } from '@kit.CoreFileKit'
import type { PersistedComic } from './LibraryPersistence'

export interface ComicCoverBackup { comicId: string; base64: string }

// This is also a standalone TaskPool entry point. Keep its dependencies free of ArkUI state.
/** @throws 自定义封面路径无效或读取失败时向备份任务传播。 */
@Concurrent
export function readComicCoversForBackup(filesDir: string, comics: PersistedComic[], enhanced: boolean): ComicCoverBackup[] {
  const covers: ComicCoverBackup[] = []
  for (const comic of comics) {
    const uri = enhanced ? comic.enhancedCoverUri : comic.customCoverUri
    if (!uri) continue
    const path = new fileUri.FileUri(uri).path
    // Only assets owned by this feature can enter a portable backup.
    if (!path.startsWith(`${filesDir}/comic-custom-covers/`) || path.includes('/../')) throw new Error('custom_cover_path_invalid')
    const file = fs.openSync(path, fs.OpenMode.READ_ONLY)
    try {
      const bytes = new ArrayBuffer(fs.statSync(file.fd).size)
      let read = fs.readSync(file.fd, bytes)
      if (read < 0 || read > bytes.byteLength || (read === 0 && bytes.byteLength > 0)) {
        throw new Error('custom_cover_read_incomplete')
      }
      // A partial read must not turn a valid cover into a failed backup.
      while (read < bytes.byteLength) {
        const chunk = new ArrayBuffer(Math.min(128 * 1024, bytes.byteLength - read))
        const count = fs.readSync(file.fd, chunk)
        if (count <= 0 || count > chunk.byteLength) throw new Error('custom_cover_read_incomplete')
        new Uint8Array(bytes, read, count).set(new Uint8Array(chunk, 0, count))
        read += count
      }
      covers.push({ comicId: comic.id, base64: buffer.from(bytes).toString('base64') })
    } finally { fs.closeSync(file) }
  }
  return covers
}

/** @throws 读取封面备份任务失败时向调用者传播。 */
export async function exportComicCovers(context: common.Context, libraryJson: string,
  enhanced: boolean = false): Promise<ComicCoverBackup[]> {
  const document = JSON.parse(libraryJson) as Record<string, Object>
  return await taskpool.execute(readComicCoversForBackup, context.filesDir, document['comics'] as PersistedComic[],
    enhanced) as ComicCoverBackup[]
}
