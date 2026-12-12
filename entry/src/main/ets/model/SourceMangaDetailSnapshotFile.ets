import { buffer } from '@kit.ArkTS'
import { fileIo as fs } from '@kit.CoreFileKit'
import type { SourceMangaDetailSnapshotRecord } from './SourceMangaDetailSnapshotCache'
import { SOURCE_DETAIL_CACHE_SCHEMA_VERSION, SOURCE_DETAIL_CACHE_MAX_RECORDS, SOURCE_DETAIL_CACHE_MAX_CHARS,
  validSourceDetailCacheRecord } from './SourceMangaDetailSnapshotRecord'

/** File access and serialization run off the UI thread. The caller serializes writes and clears. */
interface SourceMangaDetailSnapshotCacheDocument {
  schemaVersion: number
  records: SourceMangaDetailSnapshotRecord[]
}

/** @throws 缓存文件读取或解析失败时交由快照持久化层处理。 */
@Concurrent
export function readDetailCache(path: string): SourceMangaDetailSnapshotRecord[] {
  if (!fs.accessSync(path)) return []
  const parsed = JSON.parse(fs.readTextSync(path, { encoding: 'utf-8' })) as SourceMangaDetailSnapshotCacheDocument
  if (parsed.schemaVersion !== SOURCE_DETAIL_CACHE_SCHEMA_VERSION || !Array.isArray(parsed.records)) return []
  return parsed.records.filter((record: SourceMangaDetailSnapshotRecord): boolean => validSourceDetailCacheRecord(record))
    .sort((left: SourceMangaDetailSnapshotRecord, right: SourceMangaDetailSnapshotRecord): number =>
      right.lastAccessAt - left.lastAccessAt)
    .slice(0, SOURCE_DETAIL_CACHE_MAX_RECORDS)
}

/** @throws 缓存写入、同步或发布失败时交由快照持久化层记录。 */
@Concurrent
export async function writeDetailCache(root: string, path: string, records: SourceMangaDetailSnapshotRecord[]): Promise<void> {
  if (!await fs.access(root)) {
    try {
      await fs.mkdir(root)
    } catch (error) {
      if (!await fs.access(root)) throw error as Error
    }
  }
  // Keep the same contiguous prefix as removing oldest records one by one.
  // v1 always retains the newest complete catalog, even when it alone is over the limit.
  const prefix = '{"schemaVersion":' + SOURCE_DETAIL_CACHE_SCHEMA_VERSION + ',"records":['
  const suffix = ']}'
  const rows: string[] = []
  let length = prefix.length + suffix.length
  for (const record of records) {
    const row = JSON.stringify(record)
    length += row.length + (rows.length > 0 ? 1 : 0)
    if (rows.length > 0 && length > SOURCE_DETAIL_CACHE_MAX_CHARS) break
    rows.push(row)
    if (length >= SOURCE_DETAIL_CACHE_MAX_CHARS) break
  }
  const payload = prefix + rows.join(',') + suffix
  const temporary = `${path}.tmp`
  let file: fs.File | undefined = undefined
  try {
    file = await fs.open(temporary, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    const written = await fs.write(file.fd, payload, { encoding: 'utf-8' })
    if (written !== buffer.byteLength(payload, 'utf-8')) throw new Error('source_detail_cache_write_incomplete')
    await fs.fsync(file.fd)
    await fs.close(file)
    file = undefined
    await fs.rename(temporary, path)
  } finally {
    if (file !== undefined) {
      try { await fs.close(file) } catch (_error) {}
    }
    try { if (await fs.access(temporary)) await fs.unlink(temporary) } catch (_error) {}
  }
}
