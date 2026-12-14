import type { BackupPersonalItem } from './BackupSelection'
import { common } from '@kit.AbilityKit'
import { appMembership } from '../membership/MembershipService'
import { fileIo as fs, fileUri } from '@kit.CoreFileKit'
import { photoAccessHelper } from '@kit.MediaLibraryKit'
import { image } from '@kit.ImageKit'
import { util } from '@kit.ArkTS'
import { Comic, copyComicShell, sameComicIdentity } from './ComicModels'
import { LibraryStore } from './LibraryStore'
import { LibraryStorePersistenceService, upsertComicAndPersistLibraryStore } from './LibraryPersistence'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import type { BackupRestoreItems } from './BackupRestoreAttachments'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import type { ComicCoverBackup } from './ComicCoverBackupExport'

/** @throws 选择、读取或校验封面失败时向调用者传播。 */
export async function selectComicCover(context: common.UIAbilityContext): Promise<string | undefined> {
  const result = await new photoAccessHelper.PhotoViewPicker().select({
    MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE, maxSelectNumber: 1,
  })
  if (result.photoUris.length === 0) return undefined
  return copyCustomCover(context, result.photoUris[0])
}

/** Copy the selected bytes out of the picker or the evictable source cache.
 * @throws A failed copy or invalid image leaves the existing cover intact. */
export async function copyCustomCover(context: common.UIAbilityContext, sourceUri: string): Promise<string> {
  const directory = `${context.filesDir}/comic-custom-covers`
  if (!await fs.access(directory)) await fs.mkdir(directory)
  const path = `${directory}/${util.generateRandomUUID()}.img`
  const picked = await fs.open(sourceUri, fs.OpenMode.READ_ONLY)
  try {
    await fs.copyFile(picked.fd, path)
    const source = image.createImageSource(path)
    try { await source.getImageInfo() } finally { await source.release() }
    return fileUri.getUriFromPath(path)
  } catch (error) {
    try { await fs.unlink(path) } catch (_) {}
    throw error as Error
  } finally { await fs.close(picked) }
}

/** Commit against the latest library value after the asynchronous picker returns. */
export function saveComicPersonalization(library: LibraryStore, persistence: LibraryStorePersistenceService,
  baseline: Comic, notes: string | undefined, customCover: string | undefined, resetCover: boolean = false): void {
  if (BackupRestoreActivity.isRestoring()) throw new Error('backup_restore_busy')
  const current = library.getComic(baseline.id)
  if (current === undefined || !sameComicIdentity(baseline, current)) throw new Error('comic_changed')
  const next = copyComicShell(current)
  if (notes !== undefined) next.personalNotes = notes.length === 0 ? undefined : notes
  if (resetCover || customCover !== undefined) {
    next.enhancedCoverUri = undefined
    next.enhancedCoverModel = undefined
  }
  if (resetCover) {
    next.coverUri = next.sourceCoverUri
    next.customCoverUri = undefined
    next.sourceCoverUri = undefined
  } else if (customCover !== undefined) {
    if (!next.customCoverUri) next.sourceCoverUri = next.coverUri
    next.customCoverUri = customCover
    next.coverUri = customCover
  }
  next.updatedAt = Date.now()
  upsertComicAndPersistLibraryStore(library, persistence, next, false)
}

export function saveComicCoverEnhancement(library: LibraryStore, persistence: LibraryStorePersistenceService,
  baseline: Comic, cover: string | undefined, model: string | undefined): Comic {
  if (cover !== undefined && !appMembership.hasProAccess()) throw new Error('membership_pro_required')
  if (BackupRestoreActivity.isRestoring() || BackupRestoreActivity.deviceSyncIsCommitting()) {
    throw new Error('backup_restore_busy')
  }
  const current = library.getComic(baseline.id)
  if (current === undefined || !sameComicIdentity(baseline, current) ||
    current.coverUri !== baseline.coverUri || current.customCoverUri !== baseline.customCoverUri ||
    current.enhancedCoverUri !== baseline.enhancedCoverUri) {
    throw new Error('comic_cover_changed')
  }
  const next = copyComicShell(current)
  next.enhancedCoverUri = cover
  next.enhancedCoverModel = model
  upsertComicAndPersistLibraryStore(library, persistence, next, false)
  return next
}

/** Keep the source bytes for smaller covers. Downsample only a private inference input.
 * @throws 封面读取、降采样或文件关闭失败时向调用者传播。 */
export async function prepareComicCoverEnhancementInput(uri: string, target: string, maxEdge: number): Promise<void> {
  const file = await fs.open(uri, fs.OpenMode.READ_ONLY)
  let source: image.ImageSource | undefined
  let pixels: image.PixelMap | undefined
  let packer: image.ImagePacker | undefined
  try {
    source = image.createImageSource(file.fd)
    const size = (await source.getImageInfo()).size
    if (size.width <= 0 || size.height <= 0) throw new Error('cover_invalid_dimensions')
    const scale = maxEdge / Math.max(size.width, size.height)
    if (scale >= 1) {
      // The decoder may have read ahead on its descriptor. Copy from a fresh
      // handle so the small-cover branch always starts at the original bytes.
      const original = await fs.open(uri, fs.OpenMode.READ_ONLY)
      try { await fs.copyFile(original.fd, target) } finally { await fs.close(original) }
      return
    }
    // Use an equal scale on both axes. A lossless temporary PNG avoids adding
    // another JPEG generation before enhancement. The original is the preview source.
    const desiredSize: image.Size = {
      width: Math.max(1, Math.floor(size.width * scale)),
      height: Math.max(1, Math.floor(size.height * scale)),
    }
    pixels = await source.createPixelMap({ editable: false, desiredSize })
    packer = image.createImagePacker()
    const out = await fs.open(target, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    try {
      await packer.packToFile(pixels, out.fd, { format: 'image/png', quality: 100 })
    } finally { await fs.close(out) }
    DiagnosticLogger.info('cover-enhancement', 'source_resampled',
      `source=${size.width}x${size.height} input=${desiredSize.width}x${desiredSize.height}`)
  } finally {
    await packer?.release().catch((): void => {})
    await pixels?.release().catch((): void => {})
    await source?.release().catch((): void => {})
    await fs.close(file)
  }
}

/** Use an immutable file so different cover versions never alias a decoded image.
 * @throws 准备或校验封面失败时清理候选并向调用者传播。 */
export async function stageEnhancedComicCover(context: common.Context, sourcePath: string): Promise<string> {
  const directory = `${context.filesDir}/comic-custom-covers`
  if (!await fs.access(directory)) await fs.mkdir(directory)
  const path = `${directory}/${util.generateRandomUUID()}.jpg`
  try {
    await fs.copyFile(sourcePath, path)
    const file = await fs.open(path, fs.OpenMode.READ_WRITE)
    try { await fs.fsync(file.fd) } finally { await fs.close(file) }
    const source = image.createImageSource(path)
    try { await source.getImageInfo() } finally { await source.release() }
    return fileUri.getUriFromPath(path)
  } catch (error) {
    await discardPreparedComicCovers([path])
    throw error as Error
  }
}

/** Build new immutable files before replacing any live library record. Rollback keeps the old files.
 * @throws 封面准备失败时向备份恢复流程传播，由恢复流程回滚。 */
export async function prepareRestoredComicCovers(directory: string, comics: BackupPersonalItem[],
  covers: ComicCoverBackup[] | undefined, enhancements?: ComicCoverBackup[],
  coverItems?: BackupRestoreItems<ComicCoverBackup>, enhancementItems?: BackupRestoreItems<ComicCoverBackup>,
  matching?: Set<string>): Promise<void> {
  await restoreComicCoverFiles(directory, comics, covers, false, coverItems, matching)
  await restoreComicCoverFiles(directory, comics, enhancements, true, enhancementItems, matching)
}

/** @throws 备份封面无效或文件准备失败时向恢复流程传播。 */
async function restoreComicCoverFiles(directory: string, comics: BackupPersonalItem[],
  covers: ComicCoverBackup[] | undefined, enhanced: boolean,
  items?: BackupRestoreItems<ComicCoverBackup>, matching?: Set<string>): Promise<void> {
  if (covers !== undefined && !Array.isArray(covers)) throw new Error('backup_custom_covers_invalid')
  const seen = new Set<string>()
  const count = items?.count ?? covers?.length ?? 0
  for (let index = 0; index < count; index++) {
    const cover = items === undefined ? covers![index] : await items.read(index)
    const comic = comics.find((row: BackupPersonalItem): boolean => row.id === cover.comicId)
    if (comic === undefined || (enhanced ? comic.enhancedCoverUri : comic.customCoverUri) === undefined || typeof cover.base64 !== 'string' || seen.has(cover.comicId)) {
      throw new Error('backup_custom_covers_invalid')
    }
    seen.add(cover.comicId)
    if (matching && !matching.has(cover.comicId)) continue
    const bytes = new util.Base64Helper().decodeSync(cover.base64)
    const data = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength)
    const source = image.createImageSource(data)
    try { await source.getImageInfo() } finally { await source.release() }
    if (!await fs.access(directory)) await fs.mkdir(directory, true)
    const path = `${directory}/${util.generateRandomUUID()}.img`
    const file = await fs.open(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY)
    try {
      if (await fs.write(file.fd, data) !== data.byteLength) throw new Error('backup_cover_write_incomplete')
      await fs.fsync(file.fd)
    } finally { await fs.close(file) }
    if (enhanced) comic.enhancedCoverUri = fileUri.getUriFromPath(path)
    else {
      comic.customCoverUri = fileUri.getUriFromPath(path)
      comic.coverUri = comic.customCoverUri
    }
  }
  if (comics.some((comic: BackupPersonalItem): boolean => (enhanced ? comic.enhancedCoverUri : comic.customCoverUri) !== undefined && !seen.has(comic.id))) {
    throw new Error('backup_custom_cover_missing')
  }
}

export async function discardPreparedComicCovers(files: string[]): Promise<void> {
  for (const path of files) { try { await fs.unlink(path) } catch (_) {} }
}

export async function discardUncommittedComicCover(context: common.Context, uri: string): Promise<void> {
  const path = new fileUri.FileUri(uri).path
  if (path.startsWith(`${context.filesDir}/comic-custom-covers/`) && !path.includes('/../')) {
    await discardPreparedComicCovers([path])
  }
}
