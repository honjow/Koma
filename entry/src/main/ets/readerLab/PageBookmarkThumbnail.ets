import { fileIo as fs } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import { relationalStore } from '@kit.ArkData'
import { util } from '@kit.ArkTS'
import { PageBookmark } from '../model/PageBookmark'
import { bookmarkDirectory, bookmarkImageName, hasBookmarkImage, removeLegacyBookmarkImage, validPageBookmarkId } from '../model/PageBookmarkFiles'
import { BackupRestoreActivity } from '../model/BackupRestoreActivity'

const pending = new Set<string>()

// Both older versions may already have discarded dialogue at the sides.
// Keep them readable until the replacement is linked successfully.
function needsThumbnail(filesDir: string, mark: PageBookmark): boolean {
  return mark.thumbPath !== bookmarkImageName(mark.id) || !hasBookmarkImage(filesDir, mark.id, mark.thumbPath)
}

/** @throws 取图或编码失败时保留旧图或占位。 */
async function encodeBookmarkImage(uri: string): Promise<ArrayBuffer> {
  const file = await fs.open(uri, fs.OpenMode.READ_ONLY)
  try {
    const source = image.createImageSource(file.fd)
    try {
      const size = (await source.getImageInfo()).size
      // Never trim the sides. Long strips start at the bookmark landing point.
      const w = size.width
      const h = w * 4 >= size.height * 3 ? size.height : Math.min(size.height, Math.floor(w / 0.75))
      const y = size.height > Math.round(h * 1.5) ? 0 : Math.floor((size.height - h) / 2)
      const ratio = Math.min(1, 1440 / Math.max(w, h))
      const pixels = await source.createPixelMap({
        desiredRegion: { x: 0, y: y, size: { width: w, height: h } },
        desiredSize: { width: Math.max(1, Math.round(w * ratio)), height: Math.max(1, Math.round(h * ratio)) },
        cropAndScaleStrategy: image.CropAndScaleStrategy.CROP_FIRST,
      })
      let scaled: image.PixelMap | undefined
      try {
        // Like CachedCoverImage, low-pass before JPEG encoding. Interpolation
        // at display time cannot recover screentones lost by a direct decode.
        const decoded = pixels.getImageInfoSync().size
        const scale = Math.min(1, Math.min(w, 480) / decoded.width, Math.min(h, 640) / decoded.height)
        if (scale < 1) {
          try {
            scaled = await pixels.createScaledPixelMap(scale, scale, image.AntiAliasingLevel.HIGH)
          } catch (_) {
            scaled = await pixels.createScaledPixelMap(scale, scale, image.AntiAliasingLevel.MEDIUM)
          }
        }
        const packer = image.createImagePacker()
        try {
          return await packer.packToData(scaled ?? pixels, { format: 'image/jpeg', quality: 85 })
        } finally { await packer.release() }
      } finally {
        try {
          if (scaled && scaled !== pixels) await scaled.release()
        } finally { await pixels.release() }
      }
    } finally { await source.release() }
  } finally { await fs.close(file) }
}

export async function fillBookmarkImage(store: relationalStore.RdbStore, filesDir: string, mark: PageBookmark,
  uri: string, allowed: () => boolean): Promise<boolean> {
  if (!validPageBookmarkId(mark.id) || !allowed() || pending.has(mark.id) || (!uri.startsWith('/') && !uri.startsWith('file://'))) return false
  const revision = BackupRestoreActivity.revision()
  const name = bookmarkImageName(mark.id)
  const path = filesDir + '/' + name
  const temp = path + '.' + util.generateRandomUUID(true) + '.tmp'
  pending.add(mark.id)
  try {
    if (!needsThumbnail(filesDir, mark)) return false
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
    if (!allowed() || BackupRestoreActivity.isRestoring() || revision !== BackupRestoreActivity.revision()) return false
    const row = store.querySqlSync('SELECT 1 FROM reader_page_bookmarks WHERE id=? AND comic_id=? AND chapter_id=? ' +
      'AND updated_at=? AND page_key=? AND page_url_hash=? AND entry_path=? AND source_index=? ' +
      'AND (thumb_path IS NULL OR thumb_path=?)',
      [mark.id, mark.comicId, mark.chapterId, mark.updatedAt, mark.pageKey, mark.pageUrlHash, mark.entryPath, mark.sourceIndex,
        mark.thumbPath ?? ''])
    try {
      if (!row.goToNextRow()) return false
    } finally { row.close() }
    // A stale observation must never overwrite a JPEG already linked by
    // another observation, including a repair of a missing current file.
    if (mark.thumbPath === name && hasBookmarkImage(filesDir, mark.id, name)) return false
    fs.renameSync(temp, path)
    try {
      store.executeSync('UPDATE reader_page_bookmarks SET thumb_path=? WHERE id=?', [name, mark.id])
    } catch (_) {
      fs.unlinkSync(path)
      return false
    }
    removeLegacyBookmarkImage(filesDir, mark.id)
    return true
  } catch (_) {
    return false
  } finally {
    pending.delete(mark.id)
    try { if (fs.accessSync(temp)) fs.unlinkSync(temp) } catch (_) {}
  }
}
