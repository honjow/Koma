import { fileIo as fs } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import { relationalStore } from '@kit.ArkData'
import { util } from '@kit.ArkTS'
import { PageBookmark } from '../model/PageBookmark'
import { bookmarkDirectory, bookmarkImagePath, validPageBookmarkId } from '../model/PageBookmarkFiles'
import { BackupRestoreActivity } from '../model/BackupRestoreActivity'

const pending = new Set<string>()

// Only derive from the displayed local asset. In particular, never ask the source or
// the download manager for a thumbnail when an imported bookmark has no JPEG.
/** @throws 读图或编码失败时由调用方降级为占位图。 */
async function encodeBookmarkImage(uri: string): Promise<ArrayBuffer> {
  const file = await fs.open(uri, fs.OpenMode.READ_ONLY)
  try {
    const source = image.createImageSource(file.fd)
    try {
      const size = (await source.getImageInfo()).size
      const w = Math.max(1, Math.min(size.width, Math.floor(size.height * 0.75)))
      const h = Math.max(1, Math.min(size.height, Math.floor(size.width / 0.75)))
      const pixels = await source.createPixelMap({
        desiredRegion: { x: Math.floor((size.width - w) / 2), y: Math.floor((size.height - h) / 2),
          size: { width: w, height: h } },
        desiredSize: { width: 216, height: 288 }, cropAndScaleStrategy: image.CropAndScaleStrategy.CROP_FIRST,
      })
      try {
        const packer = image.createImagePacker()
        try {
          const data = await packer.packToData(pixels, { format: 'image/jpeg', quality: 84 })
          if (data.byteLength <= 35840) return data
          return await packer.packToData(pixels, { format: 'image/jpeg', quality: 65 })
        } finally { await packer.release() }
      } finally { await pixels.release() }
    } finally { await source.release() }
  } finally { await fs.close(file) }
}

export async function fillBookmarkImage(store: relationalStore.RdbStore, filesDir: string, mark: PageBookmark,
  uri: string, allowed: () => boolean): Promise<boolean> {
  if (!validPageBookmarkId(mark.id) || !allowed() || pending.has(mark.id) || (!uri.startsWith('/') && !uri.startsWith('file://'))) return false
  pending.add(mark.id)
  const path = bookmarkImagePath(filesDir, mark.id)
  const temp = path + '.' + util.generateRandomUUID(true) + '.tmp'
  try {
    if (mark.thumbPath && fs.accessSync(path)) return false
    const data = await encodeBookmarkImage(uri)
    if (!allowed()) return false
    const dir = bookmarkDirectory(filesDir)
    if (!fs.accessSync(dir)) fs.mkdirSync(dir, true)
    const file = await fs.open(temp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY)
    try {
      if (await fs.write(file.fd, data) !== data.byteLength) return false
    } finally { await fs.close(file) }
    // No yield between checking the exact row, publishing and linking the JPEG.
    // A deleted/replaced row, lock, or restore invalidates late decode completions.
    if (!allowed() || BackupRestoreActivity.isRestoring()) return false
    const row = store.querySqlSync('SELECT 1 FROM reader_page_bookmarks WHERE id=? AND comic_id=? AND chapter_id=? ' +
      'AND updated_at=? AND page_key=? AND page_url_hash=? AND entry_path=? AND source_index=?',
      [mark.id, mark.comicId, mark.chapterId, mark.updatedAt, mark.pageKey, mark.pageUrlHash, mark.entryPath, mark.sourceIndex])
    try {
      if (!row.goToNextRow()) return false
    } finally { row.close() }
    fs.renameSync(temp, path)
    store.executeSync('UPDATE reader_page_bookmarks SET thumb_path=? WHERE id=?', ['page-bookmarks/' + mark.id + '.jpg', mark.id])
    return true
  } catch (_) {
    return false
  } finally {
    pending.delete(mark.id)
    try { if (fs.accessSync(temp)) fs.unlinkSync(temp) } catch (_) {}
  }
}
