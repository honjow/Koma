import { comicZipPageUri, comicZipSourceVersion } from '../import/ComicZipPage'
import { archiveImageSuffix } from '../import/ImageSortUtils'
import { nativeComicArchive } from '../import/NativeArchiveExtraction'
import { common } from '@kit.AbilityKit'
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit'
import { taskpool } from '@kit.ArkTS'
import { BusinessError, zlib } from '@kit.BasicServicesKit'
import { systemShare } from '@kit.ShareKit'
import { uniformTypeDescriptor as utd } from '@kit.ArkData'
import { OfflineDownloadedChapterStatus, OfflineDownloadStore } from './OfflineDownloadStore'
import { AppStrings } from '../i18n/AppStrings'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { SourceTextOverlay } from './SourceTextOverlay'
import { fetchAndCacheReaderRemoteSource, ReaderPageRenderKind } from './ReaderPageSourceAdapter'
import { ensureKomaContentStorageBase } from './KomaContentStorage'

export interface ChapterArchiveFile {
  path: string
  uri: string
  fileName: string
  /** A managed copy or a user document is never an export cache file. */
  borrowed?: boolean
  original?: boolean
  sourceUri?: string
  version?: string
}

export type LocalChapterWriter = (directory: string) => Promise<number>

function localFailure(code: string): boolean {
  return ['linked_archive_unavailable', 'linked_archive_changed', 'linked_archive_duplicate', 'linked_archive_mismatch',
    'linked_archive_permission', 'local_copy_missing', 'local_folder_unavailable', 'archive_original_failed',
    'archive_original_save_failed', 'archive_same_file', 'archive_save_permission', 'archive_share_failed'].includes(code)
}
export interface ArchiveChapter {
  id: string
  title: string
}

export interface WorkArchiveProgress {
  isCanceled: () => boolean
  onChapterPrepared: (count: number) => void
}

export const CHAPTER_ARCHIVE_CANCELED: string = 'chapter_archive_canceled'
const CHAPTER_ARCHIVE_INCOMPLETE: string = 'chapter_archive_incomplete:'
const CHAPTER_ARCHIVE_SAVE_FAILED: string = 'chapter_archive_save_failed'
const CHAPTER_ARCHIVE_FORMAT: string = 'chapter_archive_unsupported_image'
const CHAPTER_ARCHIVE_READ: string = 'chapter_archive_read_failed'
const CHAPTER_ARCHIVE_TEMP: string = 'chapter_archive_temp_failed'
const CHAPTER_ARCHIVE_PACK: string = 'chapter_archive_pack_failed'
interface ArchivePage { path: string; name: string; archiveEntry?: string; archiveRevision?: string; pageId?: string; sourceId?: string; overlay?: SourceTextOverlay }

export function chapterArchiveFailureText(error: Error): string {
  const code = error.message ?? ''
  if (localFailure(code)) return AppStrings.get(code)
  if (code.startsWith(CHAPTER_ARCHIVE_INCOMPLETE)) {
    const title = code.substring(CHAPTER_ARCHIVE_INCOMPLETE.length)
    return title.length > 0 ? AppStrings.format('downloads_archive_missing_chapter', title) :
      AppStrings.get('chapter_archive_download_incomplete')
  }
  if ([CHAPTER_ARCHIVE_FORMAT, CHAPTER_ARCHIVE_READ, CHAPTER_ARCHIVE_TEMP, CHAPTER_ARCHIVE_PACK,
    CHAPTER_ARCHIVE_SAVE_FAILED].includes(code)) return AppStrings.get(code)
  return AppStrings.get('chapter_archive_failed')
}


/** @throws 下载验证或导出页面检查失败时向导出任务传播。 */
@Concurrent
export function chapterArchivePagesWorker(filesDir: string, appFilesDir: string, comicId: string, chapterId: string): string {
  const imageSuffix = (path: string): string => {
    const file = fs.openSync(path, fs.OpenMode.READ_ONLY)
    const bytes = new ArrayBuffer(32)
    let count: number
    try { count = fs.readSync(file.fd, bytes) } finally { fs.closeSync(file) }
    return archiveImageSuffix(new Uint8Array(bytes, 0, count))
  }
  // Existing integrity/path checks run off the UI thread. Export only complete
  // received originals, never manifests, source URLs, sessions or credentials.
  const validation = new OfflineDownloadStore(filesDir, appFilesDir).validateDownloadedChapter(comicId, chapterId)
  if (validation.status !== OfflineDownloadedChapterStatus.DOWNLOADED || validation.manifest === undefined) {
    throw new Error('chapter_export_download_incomplete')
  }
  const pages: ArchivePage[] = validation.manifest.pages.slice()
    .sort((left, right): number => left.pageIndex - right.pageIndex)
    .map((page, index: number): ArchivePage => {
      const suffix = page.sourceTextOverlay !== undefined ? 'jpg' : (page.archiveEntry === undefined ?
        imageSuffix(page.localPath) : page.archiveEntry.substring(page.archiveEntry.lastIndexOf('.') + 1))
      const name = `${String(index + 1).padStart(5, '0')}.${suffix}`
      if (page.sourceTextOverlay === undefined) return { path: page.localPath, name, archiveEntry: page.archiveEntry }
      return { path: page.localPath, name, archiveEntry: page.archiveEntry, archiveRevision: page.contentHash, pageId: page.pageId, sourceId: validation.manifest?.sourceId,
        overlay: page.sourceTextOverlay }
    })
  return JSON.stringify(pages)
}

function xml(value: string): string {
  return value.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;').replace(/'/g, '&apos;').replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/g, '')
}

export async function prepareChapterArchive(context: common.UIAbilityContext,
  comicId: string, chapterId: string, comicTitle: string, chapterTitle: string,
  local?: LocalChapterWriter): Promise<ChapterArchiveFile> {
  return await prepareArchive(context, comicId, comicTitle, [{ id: chapterId, title: chapterTitle }], chapterTitle, undefined, local)
}

export async function prepareWorkArchive(context: common.UIAbilityContext, comicId: string, comicTitle: string,
  chapters: ArchiveChapter[], progress: WorkArchiveProgress): Promise<ChapterArchiveFile> {
  return await prepareArchive(context, comicId, comicTitle, chapters, undefined, progress)
}

async function prepareArchive(context: common.UIAbilityContext, comicId: string, comicTitle: string,
  chapters: ArchiveChapter[], singleChapterTitle?: string, progress?: WorkArchiveProgress,
  local?: LocalChapterWriter): Promise<ChapterArchiveFile> {
  const checkCanceled = (): void => {
    if (progress?.isCanceled()) throw new Error(CHAPTER_ARCHIVE_CANCELED)
  }
  if (chapters.length === 0) throw new Error('chapter_archive_empty')
  checkCanceled()
  const title = singleChapterTitle === undefined || (local !== undefined && singleChapterTitle === comicTitle)
    ? comicTitle : `${comicTitle} - ${singleChapterTitle}`
  const fileName = title.replace(/[\\/:*?"<>|\u0000-\u001f]/g, '_').slice(0, 140) + '.cbz'
  let directory = ''
  let staging = ''
  let path = ''
  const copied: string[] = []
  const chapterBookmarks: string[] = []
  let pageCount = 0
  let ready = false
  let stage = CHAPTER_ARCHIVE_READ
  try {
    const storageBase = local === undefined ? await ensureKomaContentStorageBase(context) : ''
    stage = CHAPTER_ARCHIVE_TEMP
    directory = await createExportDirectory(context.cacheDir)
    staging = `${directory}/pages`
    path = `${directory}/${fileName}`
    await fs.mkdir(staging)
    if (local !== undefined) {
      stage = CHAPTER_ARCHIVE_READ
      pageCount = await local(staging)
      if (pageCount < 1) throw new Error(CHAPTER_ARCHIVE_READ)
    }
    for (let index = 0; local === undefined && index < chapters.length; index += 1) {
      checkCanceled()
      stage = CHAPTER_ARCHIVE_READ
      const chapter = chapters[index]
      let plan: string
      try {
        plan = await taskpool.execute(chapterArchivePagesWorker, storageBase, context.filesDir, comicId, chapter.id) as string
      } catch (error) {
        const code = (error as Error).message
        if (code?.includes('chapter_export_download_incomplete')) {
          throw new Error(CHAPTER_ARCHIVE_INCOMPLETE + (progress === undefined ? '' : chapter.title))
        }
        if (code?.includes('chapter_export_image_format_unknown')) throw new Error(CHAPTER_ARCHIVE_FORMAT)
        throw error as Error
      }
      const pages = JSON.parse(plan) as ArchivePage[]
      // ComicInfo indexes the sorted image list from zero. Preserve the user's
      // chosen chapter order so a reimported work can navigate to each chapter.
      if (progress !== undefined && pages.length > 0) {
        chapterBookmarks.push(`<Page Image="${pageCount}" Bookmark="${xml(chapter.title)}"/>`)
      }
      for (const page of pages) {
        checkCanceled()
        stage = CHAPTER_ARCHIVE_READ
        // A CBZ cannot carry the local overlay descriptor. Export the Reader
        // presentation while retaining original download bytes and hash.
        const sourcePath = page.overlay === undefined ? page.path : await fetchAndCacheReaderRemoteSource({
          kind: ReaderPageRenderKind.LOCAL_FILE_IMAGE,
          uri: page.archiveEntry === undefined ? `file://${page.path}` : comicZipPageUri(page.path, page.archiveEntry, page.archiveRevision),
          imageUri: page.path,
          pageId: page.pageId, sourceRuntimeId: page.sourceId, sourceTextOverlay: page.overlay, skipBannerFilter: true,
        }, context)
        pageCount += 1
        const name = progress === undefined ? page.name :
          `${String(pageCount).padStart(8, '0')}${page.name.substring(page.name.lastIndexOf('.'))}`
        copied.push(`${staging}/${name}`)
        stage = CHAPTER_ARCHIVE_TEMP
        try {
          const target = copied[copied.length - 1]
          if (page.archiveEntry !== undefined && page.overlay === undefined) {
            await nativeComicArchive.copyZipEntry(page.path, page.archiveEntry, 128 * 1024 * 1024, target)
          } else {
            await fs.copyFile(sourcePath, target)
          }
        } catch (error) {
          if (!fs.accessSync(sourcePath)) stage = CHAPTER_ARCHIVE_READ
          throw error as Error
        }
      }
      progress?.onChapterPrepared(index + 1)
    }
    checkCanceled()
    stage = CHAPTER_ARCHIVE_TEMP
    const metadataPath = `${staging}/ComicInfo.xml`
    copied.push(metadataPath)
    const metadata = await fs.open(metadataPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY)
    try {
      await fs.write(metadata.fd, `<?xml version="1.0" encoding="UTF-8"?><ComicInfo><Title>${xml(singleChapterTitle ?? comicTitle)}</Title>` +
        `<Series>${xml(comicTitle)}</Series><PageCount>${pageCount}</PageCount>` +
        `${chapterBookmarks.length > 0 ? `<Pages>${chapterBookmarks.join('')}</Pages>` : ''}</ComicInfo>`)
    } finally { await fs.close(metadata) }
    stage = CHAPTER_ARCHIVE_PACK
    await zlib.compressFile(staging, path + '.zip', { level: zlib.CompressLevel.COMPRESS_LEVEL_NO_COMPRESSION })
    checkCanceled()
    await fs.rename(path + '.zip', path)
    // Keep this immutable cache file for the receiving app after the panel closes.
    const uri = fileUri.getUriFromPath(path)
    ready = true
    return { path, uri, fileName }
  } catch (error) {
    if (path.length > 0) {
      try { await fs.unlink(path + '.zip') } catch (_) {}
      try { await fs.unlink(path) } catch (_) {}
    }
    const code = (error as Error).message ?? ''
    if (localFailure(code) || code === CHAPTER_ARCHIVE_TEMP || code === CHAPTER_ARCHIVE_CANCELED ||
      code === CHAPTER_ARCHIVE_FORMAT || code.startsWith(CHAPTER_ARCHIVE_INCOMPLETE)) {
      throw error as Error
    }
    DiagnosticLogger.warn('downloads', stage, 'code=' + String((error as BusinessError).code ?? 0))
    throw new Error(stage)
  } finally {
    for (const copiedPath of copied) { try { await fs.unlink(copiedPath) } catch (_) {} }
    if (staging.length > 0) { try { await fs.rmdir(staging) } catch (_) {} }
    if (!ready && directory.length > 0) { try { await fs.rmdir(directory) } catch (_) {} }
  }
}

/** Handed-off URIs must still work after ShareKit dismisses the panel.
 * Sweep only this app's earlier, completed export directories.
 * @throws 缓存无法枚举时由准备入口跳过这次清理，仍可继续导出。 */
async function sweepOldExports(cacheDir: string): Promise<void> {
  const cutoff = Date.now() - 24 * 60 * 60 * 1000
  const names = await fs.listFile(cacheDir, { recursion: false })
  for (const name of names) {
    if (!/^chapter-export-[a-z0-9]{6}$/i.test(name)) continue
    const directory = `${cacheDir}/${name}`
    try {
      const info = await fs.stat(directory)
      if (info.isDirectory() && info.mtime * 1000 < cutoff) await fs.rmdir(directory)
    } catch (_error) { /* Another cache sweep may have removed it. */ }
  }
}

let lastSweep: number = 0

/** @throws 创建失败时由导出或分享入口报告临时空间不可用。 */
export async function createExportDirectory(cacheDir: string): Promise<string> {
  if (Date.now() - lastSweep > 60 * 60 * 1000) {
    lastSweep = Date.now()
    void sweepOldExports(cacheDir).catch((): void => {})
  }
  return fs.mkdtemp(`${cacheDir}/chapter-export-XXXXXX`)
}

// A failed save can leave the system picker pointing back at a read-only
// directory. Suggest Documents on the next attempt only. The user still
// confirms the exact destination and grants access to that one file.
let suggestDocuments = false

function documentPath(uri?: string): string {
  if (uri === undefined || !uri.startsWith('file://docs/')) return ''
  try { return new fileUri.FileUri(uri).path } catch (_error) { return '' }
}

export async function saveChapterArchive(context: common.UIAbilityContext, file: ChapterArchiveFile): Promise<boolean> {
  let source: fs.File | undefined
  let target: fs.File | undefined
  let stage = 'picker'
  let downloadTarget = false
  try {
    const suffix = file.fileName.substring(file.fileName.lastIndexOf('.'))
    const label = file.original ? suffix.substring(1).toUpperCase() : AppStrings.get('chapter_archive_type')
    const options = new picker.DocumentSaveOptions()
    options.newFileNames = [file.fileName]
    options.fileSuffixChoices = [label + '|' + suffix]
    if (suggestDocuments) options.defaultFilePathUri = 'file://docs/storage/Users/currentUser/Documents'
    // Ask the picker to defer creation. Some providers still create an
    // empty file. A returned URI alone never means a successful save.
    const create = canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection')
    if (create) options.autoCreateEmptyFile = false
    const targets = await new picker.DocumentViewPicker(context).save(options)
    if (targets.length === 0) return false
    downloadTarget = targets[0].startsWith('file://docs/storage/Users/currentUser/Download/')
    const document = documentPath(targets[0])
    if (targets[0] === file.sourceUri || targets[0] === file.uri ||
      (document.length > 0 && (document === file.path || document === documentPath(file.sourceUri)))) {
      throw new Error('archive_same_file')
    }
    stage = 'source'
    source = await fs.open(file.path, fs.OpenMode.READ_ONLY)
    if (file.version !== undefined && await comicZipSourceVersion(source.fd) !== file.version) {
      throw new Error('linked_archive_changed')
    }
    stage = 'destination'
    const input = await fs.stat(source.fd)
    if (input.size === 0) throw new Error(file.original ? 'archive_original_failed' : CHAPTER_ARCHIVE_READ)
    // A second URI may point to the same file. Compare before truncation.
    target = await fs.open(targets[0], create ? fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE : fs.OpenMode.READ_WRITE)
    stage = 'inspect'
    const output = await fs.stat(target.fd)
    if (input.ino > 0 && input.ino === output.ino) throw new Error('archive_same_file')
    stage = 'copy'
    if (output.size > 0) await fs.truncate(target.fd, 0)
    await fs.copyFile(source.fd, target.fd, 0)
    if ((await fs.stat(target.fd)).size !== input.size) throw new Error(CHAPTER_ARCHIVE_SAVE_FAILED)
    if (file.version !== undefined && await comicZipSourceVersion(source.fd) !== file.version) {
      throw new Error('linked_archive_changed')
    }
    suggestDocuments = false
    return true
  } catch (error) {
    if (localFailure((error as Error).message)) throw error as Error
    DiagnosticLogger.warn('downloads', CHAPTER_ARCHIVE_SAVE_FAILED,
      'stage=' + stage + ' code=' + String((error as BusinessError).code ?? 0))
    const code = Number((error as BusinessError).code)
    if (stage !== 'source' && stage !== 'picker' && (code === 13900001 || code === 13900012)) {
      suggestDocuments = downloadTarget
      throw new Error('archive_save_permission')
    }
    if (file.original) throw new Error('archive_original_save_failed')
    throw new Error(stage === 'source' ? CHAPTER_ARCHIVE_READ : CHAPTER_ARCHIVE_SAVE_FAILED)
  } finally {
    if (target !== undefined) { try { await fs.close(target) } catch (_) {} }
    if (source !== undefined) { try { await fs.close(source) } catch (_) {} }
  }
}

export async function discardPreparedArchive(file: ChapterArchiveFile): Promise<void> {
  if (file.borrowed) return
  try {
    await fs.unlink(file.path)
    await fs.rmdir(file.path.substring(0, file.path.lastIndexOf('/')))
  } catch (_) {}
}

/** One presentation owner per page; the prepared archive outlives the system panel. */
export class ChapterArchiveActions {
  private sharing?: systemShare.ShareController
  private busy: boolean = false

  async perform(context: common.UIAbilityContext, comicId: string, chapterId: string,
    comicTitle: string, chapterTitle: string, share: boolean, isActive: () => boolean, local?: LocalChapterWriter): Promise<void> {
    return this.performFile(context, share, isActive, (): Promise<ChapterArchiveFile> =>
      prepareChapterArchive(context, comicId, chapterId, comicTitle, chapterTitle, local))
  }

  async performFile(context: common.UIAbilityContext, share: boolean, isActive: () => boolean,
    prepare: () => Promise<ChapterArchiveFile>): Promise<void> {
    if (this.busy || this.sharing !== undefined) return
    this.busy = true
    let file: ChapterArchiveFile | undefined
    let handedOff = false
    try {
      file = await prepare()
      if (!isActive()) return
      if (share) {
        const controller = new systemShare.ShareController(new systemShare.SharedData({
          utd: utd.UniformDataType.FILE, title: file.fileName, uri: file.uri,
        }))
        this.sharing = controller
        const dismiss = (): void => { controller.off('dismiss', dismiss); if (this.sharing === controller) this.sharing = undefined }
        controller.on('dismiss', dismiss)
        try { await controller.show(context, { selectionMode: systemShare.SelectionMode.SINGLE,
          previewMode: systemShare.SharePreviewMode.DEFAULT }) }
        catch (_error) { dismiss(); throw new Error('archive_share_failed') }
        handedOff = true
      } else {
        await saveChapterArchive(context, file)
      }
    } finally {
      if (file !== undefined && !handedOff) await discardPreparedArchive(file)
      this.busy = false
    }
  }
}
