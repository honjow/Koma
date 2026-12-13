import { isComicZip } from './ComicZipPage'
import { taskpool, util } from '@kit.ArkTS'
import { BusinessError } from '@kit.BasicServicesKit'
import { common } from '@kit.AbilityKit'
import { fileIo as fs, picker } from '@kit.CoreFileKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { AppStrings } from '../i18n/AppStrings'
import { Comic } from '../model/ComicModels'
import { ensureKomaContentStorageBase } from '../model/KomaContentStorage'
import {
  ArchiveExtractionResult,
  ArchiveExtractionService,
  ArchiveExtractionCachePaths,
} from './ArchiveExtractionService'
import {
  getBaseName,
  isEpubArchivePath,
  isSupportedArchivePath,
  isSupportedImagePath,
  stripExtension,
} from './ImageSortUtils'
import {
  LocalImageImportCandidate,
  LocalImageImportResult,
  buildComicFromLocalImages,
} from './LocalImageImportService'
import { LocalLibraryFolderScanResult } from '../model/LocalLibraryFolderContract'
import { discoverLocalLibraryFolder } from './LocalLibraryFolderDiscovery'
import {
  canImportLocalLibraryFolder,
  activateLocalLibraryFolderAccess,
  persistLocalLibraryFolderAccess,
} from '../model/LocalLibraryFolderAccessService'
import {
  LOCAL_ARCHIVE_DEBUG_STEP_CACHE_PATHS,
  LOCAL_ARCHIVE_DEBUG_STEP_COPY_FAILED,
  LOCAL_ARCHIVE_DEBUG_STEP_COPY_STARTED,
  LOCAL_ARCHIVE_DEBUG_STEP_COPY_SUCCEEDED,
  LOCAL_ARCHIVE_DEBUG_STEP_EXTRACTION_FAILED,
  LOCAL_ARCHIVE_DEBUG_STEP_EXTRACTION_STARTED,
  LOCAL_ARCHIVE_DEBUG_STEP_EXTRACTION_SUCCEEDED,
  LOCAL_ARCHIVE_DEBUG_STEP_IMPORT_FAILED,
  LOCAL_ARCHIVE_DEBUG_STEP_IMPORT_SUCCEEDED,
  LOCAL_ARCHIVE_DEBUG_STEP_PICKER_RETURNED,
  LOCAL_ARCHIVE_DEBUG_STEP_PICKER_STARTED,
  LocalArchiveImportDebugEvent,
  LocalArchiveImportDebugSink,
} from './LocalImportDebugModels'

export interface LocalArchiveImportSelection {
  sourceUri: string
  sandboxZipPath: string
  extractionDir: string
  cacheRootDir: string
}

export interface LocalArchiveImportResult extends LocalArchiveImportSelection {
  status: 'succeeded'
  extractionResult: ArchiveExtractionResult
}

export interface LocalArchiveImportBatchResult {
  succeededCount: number
  failedCount: number
  passwordRequiredCount: number
  permissionFailureCount?: number
}

/** An empty choice keeps managed-copy imports. Dismissing the confirmation
 * returns undefined before a directory, permission or shelf row is created. */
export interface LocalArchiveImportChoice {
  importOriginal?: (uri: string) => Promise<void>
}

export interface LocalImageImportSelection {
  sourceUris: string[]
  copiedImages: LocalImageImportCandidate[]
  extractionDir: string
  cacheRootDir: string
}

export interface LocalImageImportSucceededResult extends LocalImageImportSelection {
  status: 'succeeded'
  importResult: LocalImageImportResult
}

export interface LocalImageImportFailedResult {
  status: 'failed'
  sourceUris: string[]
  extractionDir?: string
  cacheRootDir?: string
  error: string
}

export type LocalImageImportItemResult = LocalImageImportSucceededResult | LocalImageImportFailedResult

export interface LocalArchiveImportRequest {
  context: common.UIAbilityContext
  sourceUri: string
  storageBase?: string
  title?: string
  comicId?: string
  importedAt?: number
}

export interface LocalImageImportRequest {
  context: common.UIAbilityContext
  sourceUris: string[]
  storageBase?: string
  title?: string
  comicId?: string
  importedAt?: number
}

export interface LocalFolderImportSucceededResult {
  status: 'succeeded'
  rootUri: string
  scanResult: LocalLibraryFolderScanResult
}

export interface LocalFolderImportFailedResult {
  status: 'failed'
  rootUri?: string
  error: string
}

export type LocalFolderImportItemResult = LocalFolderImportSucceededResult | LocalFolderImportFailedResult

export interface LocalFolderRuntimeRescanResult {
  status: 'succeeded' | 'reselect_required' | 'failed'
  scanResult?: LocalLibraryFolderScanResult
  error?: string
}

export const ARCHIVE_FILE_SUFFIX_FILTER = 'Comic archives|.zip,.cbz,.rar,.cbr,.7z,.cb7,.tar,.cbt,.epub,.pdf'
export const IMAGE_FILE_SUFFIX_FILTER = 'Images(.jpg, .jpeg, .png, .webp, .gif, .bmp, .avif)|.jpg,.jpeg,.png,.webp,.gif,.bmp,.avif'

const LOCAL_IMPORT_ERROR_COPY_FAILED = 'copy_failed'
const LOCAL_IMPORT_ERROR_EXTRACTION_FAILED = 'extraction_failed'
const LOCAL_IMPORT_ERROR_IMPORT_FAILED = 'import_failed'
const LOCAL_IMPORT_PDF_PASSWORD_REQUIRED = 'pdf_password_required'
const LOCAL_IMPORT_ERROR_IMAGE_IMPORT_FAILED = 'image_import_failed'
const LOCAL_IMPORT_ERROR_FOLDER_PICKER_FAILED = 'folder_picker_failed'
const LOCAL_IMPORT_ERROR_FOLDER_ACCESS_FAILED = 'folder_access_failed'
const LOCAL_IMPORT_ERROR_FOLDER_SCAN_FAILED = 'folder_scan_failed'

function assertSupportedPickedArchive(sourceUri: string): void {
  if (!isSupportedArchivePath(sourceUri)) {
    throw new Error(`Unsupported archive picker result: ${sourceUri}`)
  }
}

function closeFileQuietly(file: fs.File | undefined): void {
  if (file === undefined) {
    return
  }
  try {
    fs.closeSync(file)
  } catch (_err) {
  }
}

function normalizeImportCachePath(value: string): string {
  let normalized = value.replace(/\\/g, '/').trim()
  while (normalized.length > 1 && normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1)
  }
  return normalized
}

function joinImportCachePath(parent: string, child: string): string {
  const left = normalizeImportCachePath(parent)
  const right = normalizeImportCachePath(child).replace(/^\/+/, '').replace(/\/+$/, '')
  if (left === '/') {
    return right.length === 0 ? left : `/${right}`
  }
  return right.length === 0 ? left : `${left}/${right}`
}

function hasUnsafeImportCachePathSegment(path: string): boolean {
  const normalized = normalizeImportCachePath(path)
  if (normalized === '/') {
    return false
  }
  return normalized.split('/').some((segment, index) => {
    if (segment === '.' || segment === '..') {
      return true
    }
    return segment.length === 0 && index > 0
  })
}

export function assertSafeComputedArchiveImportCacheRoot(cacheDir: string, cacheRootDir: string): void {
  const normalizedCacheDir = normalizeImportCachePath(cacheDir)
  const normalizedRootDir = normalizeImportCachePath(cacheRootDir)
  const importParentDir = joinImportCachePath(normalizedCacheDir, 'import')
  if (
    hasUnsafeImportCachePathSegment(normalizedCacheDir) ||
    hasUnsafeImportCachePathSegment(normalizedRootDir) ||
    normalizedRootDir === importParentDir ||
    !normalizedRootDir.startsWith(`${importParentDir}/`)
  ) {
    throw new Error(`Refusing to delete outside computed archive import cache root: ${cacheRootDir}`)
  }
}

export function createArchiveDocumentSelectOptions(maxSelectNumber: number = 100): picker.DocumentSelectOptions {
  const options = new picker.DocumentSelectOptions()
  options.fileSuffixFilters = [ARCHIVE_FILE_SUFFIX_FILTER]
  options.maxSelectNumber = maxSelectNumber
  return options
}

export function createImageDocumentSelectOptions(maxSelectNumber: number = 300): picker.DocumentSelectOptions {
  const options = new picker.DocumentSelectOptions()
  options.fileSuffixFilters = [IMAGE_FILE_SUFFIX_FILTER]
  options.maxSelectNumber = maxSelectNumber
  return options
}

export function createFolderDocumentSelectOptions(maxSelectNumber: number = 1): picker.DocumentSelectOptions {
  const options = new picker.DocumentSelectOptions()
  options.selectMode = picker.DocumentSelectMode.FOLDER
  options.maxSelectNumber = maxSelectNumber
  return options
}

export async function pickArchiveUris(context: common.UIAbilityContext, maxSelectNumber: number = 100): Promise<string[]> {
  const documentPicker = new picker.DocumentViewPicker(context)
  return documentPicker.select(createArchiveDocumentSelectOptions(maxSelectNumber))
}

export async function pickImageUris(context: common.UIAbilityContext, maxSelectNumber: number = 300): Promise<string[]> {
  const documentPicker = new picker.DocumentViewPicker(context)
  return documentPicker.select(createImageDocumentSelectOptions(maxSelectNumber))
}

export async function pickFolderUris(context: common.UIAbilityContext, maxSelectNumber: number = 1): Promise<string[]> {
  const documentPicker = new picker.DocumentViewPicker(context)
  return documentPicker.select(createFolderDocumentSelectOptions(maxSelectNumber))
}

/** @throws 压缩包类型无效或复制失败时向导入流程传播。 */
export async function copyPickedArchiveUriToSandbox(sourceUri: string, sandboxZipPath: string): Promise<void> {
  assertSupportedPickedArchive(sourceUri)
  let sourceFile: fs.File | undefined = undefined
  let targetFile: fs.File | undefined = undefined

  try {
    sourceFile = await fs.open(sourceUri, fs.OpenMode.READ_ONLY)
    targetFile = await fs.open(sandboxZipPath, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    await fs.copyFile(sourceFile.fd, targetFile.fd, 0)
  } finally {
    closeFileQuietly(sourceFile)
    closeFileQuietly(targetFile)
  }
}

function createUniqueLocalImageFileName(sourceUri: string, usedNames: Set<string>): string {
  const baseName = getBaseName(sourceUri)
  const fallbackName = baseName.length === 0 ? 'image.jpg' : baseName
  if (!usedNames.has(fallbackName)) {
    usedNames.add(fallbackName)
    return fallbackName
  }
  const extensionIndex = fallbackName.lastIndexOf('.')
  const stem = extensionIndex <= 0 ? fallbackName : fallbackName.substring(0, extensionIndex)
  const extension = extensionIndex <= 0 ? '' : fallbackName.substring(extensionIndex)
  let suffix = 2
  while (usedNames.has(`${stem}-${suffix}${extension}`)) {
    suffix += 1
  }
  const uniqueName = `${stem}-${suffix}${extension}`
  usedNames.add(uniqueName)
  return uniqueName
}

function decodePickerPathSegment(value: string): string {
  try {
    return decodeURIComponent(value)
  } catch (_err) {
    return value
  }
}

function createLocalImageImportTitle(sourceUris: string[]): string {
  if (sourceUris.length === 0) {
    return AppStrings.get('import_image_title')
  }
  const normalized = sourceUris[0].replace(/\\/g, '/').split('?')[0].split('#')[0]
  const parts = normalized.split('/').filter((part: string) => part.length > 0)
  if (parts.length > 1) {
    const parent = decodePickerPathSegment(parts[parts.length - 2]).trim()
    if (parent.length > 0 && parent !== 'file:') {
      return parent
    }
  }
  const fallback = stripExtension(getBaseName(normalized)).trim()
  return fallback.length === 0 ? AppStrings.get('import_image_title') : decodePickerPathSegment(fallback)
}

function createPickedFolderRootName(rootUri: string): string {
  const normalized = rootUri.replace(/\\/g, '/').split('?')[0].split('#')[0]
  const fallback = decodePickerPathSegment(getBaseName(normalized)).trim()
  return fallback.length === 0 ? AppStrings.get('import_folder_title') : fallback
}

/** A scan describes the selected directory. Archive decoding and cover writes
 * belong after the resulting catalog is committed.
 * @throws 文件夹扫描任务失败时向调用者传播。 */
export async function scanPickedFolderUri(rootUri: string): Promise<LocalLibraryFolderScanResult> {
  return await taskpool.execute(new taskpool.Task(scanPickedFolderOnWorker, rootUri,
    createPickedFolderRootName(rootUri))) as LocalLibraryFolderScanResult
}

@Concurrent
async function scanPickedFolderOnWorker(rootUri: string, rootName: string): Promise<LocalLibraryFolderScanResult> {
  return await discoverLocalLibraryFolder(rootUri, rootName)
}

/** @throws 选择图片打开或复制失败时向导入流程传播。 */
export async function copyPickedImageUriToSandbox(sourceUri: string, sandboxPath: string): Promise<void> {
  let sourceFile: fs.File | undefined = undefined
  let targetFile: fs.File | undefined = undefined

  try {
    sourceFile = await fs.open(sourceUri, fs.OpenMode.READ_ONLY)
    targetFile = await fs.open(sandboxPath, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    await fs.copyFile(sourceFile.fd, targetFile.fd, 0)
  } finally {
    closeFileQuietly(sourceFile)
    closeFileQuietly(targetFile)
  }
}

export function createManagedImportPaths(filesDir: string, sourceUri?: string): ArchiveExtractionCachePaths {
  const rootDir = joinImportCachePath(joinImportCachePath(filesDir, 'import'), `v1-${util.generateRandomUUID()}`)
  assertSafeComputedArchiveImportCacheRoot(filesDir, rootDir)
  return {
    rootDir,
    archiveZipPath: joinImportCachePath(rootDir, /\.pdf$/i.test(sourceUri ?? '') ? 'document.pdf' : 'archive.zip'),
    extractionDir: joinImportCachePath(rootDir, 'extract'),
    manifestPath: joinImportCachePath(rootDir, 'manifest.json'),
  }
}

/** @throws 无法准备或创建导入目录时向调用者传播。 */
export async function createManagedImportRoot(filesDir: string, rootDir: string): Promise<void> {
  const parentDir = joinImportCachePath(filesDir, 'import')
  try {
    await fs.mkdir(parentDir, true)
  } catch (error) {
    // HarmonyOS recursive mkdir reports EEXIST for an existing target too.
    if ((error as BusinessError).code !== 13900015 || !(await fs.stat(parentDir)).isDirectory()) {
      throw new Error(`Import parent directory unavailable: ${(error as BusinessError).code}`)
    }
  }
  // Do not reuse or clear any existing content, even on an unexpected UUID collision.
  await fs.mkdir(rootDir, false)
}

/** Existing public imports stay at their recorded paths. An unavailable
 * download root cannot prevent the user from keeping a new managed copy. */
async function writableImportBase(context: common.UIAbilityContext): Promise<string> {
  try {
    const base = await ensureKomaContentStorageBase(context)
    if (base === context.filesDir) return base
    const parent = joinImportCachePath(base, 'import')
    const destination = await fs.access(parent) ? parent : base
    if (await fs.access(destination, fs.AccessModeType.WRITE)) return base
  } catch (_error) {
    // A read-only public grant can still serve older books. Leave it alone.
  }
  return context.filesDir
}

export class LocalImportCoordinator {
  private readonly archiveExtractionService: ArchiveExtractionService
  private debugSink?: LocalArchiveImportDebugSink

  constructor(archiveExtractionService: ArchiveExtractionService = new ArchiveExtractionService(), debugSink?: LocalArchiveImportDebugSink) {
    this.archiveExtractionService = archiveExtractionService
    this.debugSink = debugSink
  }

  setDebugSink(debugSink?: LocalArchiveImportDebugSink): void {
    this.debugSink = debugSink
  }

  private reportDebugEvent(event: LocalArchiveImportDebugEvent): void {
    if (this.debugSink === undefined) {
      return
    }
    event.timestamp = Date.now()
    this.debugSink(event)
  }

  /** @throws 导入目录创建或源文件复制失败时向导入流程传播。 */
  async preparePickedArchive(request: LocalArchiveImportRequest): Promise<LocalArchiveImportSelection> {
    assertSupportedPickedArchive(request.sourceUri)
    const storageBase = isComicZip(request.sourceUri) ? request.context.filesDir :
      (request.storageBase ?? request.context.filesDir)
    const paths = createManagedImportPaths(storageBase, request.sourceUri)
    this.reportDebugEvent({
      step: LOCAL_ARCHIVE_DEBUG_STEP_CACHE_PATHS,
      sourceUri: request.sourceUri,
      sandboxZipPath: paths.archiveZipPath,
      cacheRootDir: paths.rootDir,
      extractionDir: paths.extractionDir,
    })
    await createManagedImportRoot(storageBase, paths.rootDir)
    this.reportDebugEvent({
      step: LOCAL_ARCHIVE_DEBUG_STEP_COPY_STARTED,
      sourceUri: request.sourceUri,
      sandboxZipPath: paths.archiveZipPath,
    })
    try {
      await copyPickedArchiveUriToSandbox(request.sourceUri, paths.archiveZipPath)
      this.reportDebugEvent({
        step: LOCAL_ARCHIVE_DEBUG_STEP_COPY_SUCCEEDED,
        sourceUri: request.sourceUri,
        sandboxZipPath: paths.archiveZipPath,
      })
    } catch (error) {
      await fs.rmdir(paths.rootDir).catch((): void => {})
      this.reportDebugEvent({
        step: LOCAL_ARCHIVE_DEBUG_STEP_COPY_FAILED,
        sourceUri: request.sourceUri,
        sandboxZipPath: paths.archiveZipPath,
        error: LOCAL_IMPORT_ERROR_COPY_FAILED,
      })
      throw new Error(LOCAL_IMPORT_ERROR_COPY_FAILED)
    }
    return {
      sourceUri: request.sourceUri,
      sandboxZipPath: paths.archiveZipPath,
      extractionDir: paths.extractionDir,
      cacheRootDir: paths.rootDir,
    }
  }

  async importPickedArchive(request: LocalArchiveImportRequest): Promise<LocalArchiveImportResult> {
    try {
      const selection = await this.preparePickedArchive(request)
      this.reportDebugEvent({
        step: LOCAL_ARCHIVE_DEBUG_STEP_EXTRACTION_STARTED,
        sourceUri: selection.sourceUri,
        sandboxZipPath: selection.sandboxZipPath,
        extractionDir: selection.extractionDir,
      })
      let extractionResult: ArchiveExtractionResult
      try {
        extractionResult = await this.archiveExtractionService.extractArchive({
          archivePath: selection.sourceUri,
          sandboxZipPath: selection.sandboxZipPath,
          extractionDir: selection.extractionDir,
          comicId: request.comicId,
          title: request.title,
          importedAt: request.importedAt,
          cleanOutputDir: false,
          skipEpubCover: true,
          skipPdfCover: true,
        })
        this.reportDebugEvent({
          step: LOCAL_ARCHIVE_DEBUG_STEP_EXTRACTION_SUCCEEDED,
          sourceUri: selection.sourceUri,
          sandboxZipPath: selection.sandboxZipPath,
          extractionDir: selection.extractionDir,
          pageCount: extractionResult.importResult.comic.pageCount,
        })
      } catch (error) {
        await fs.rmdir(selection.cacheRootDir).catch((): void => {})
        this.reportDebugEvent({
          step: LOCAL_ARCHIVE_DEBUG_STEP_EXTRACTION_FAILED,
          sourceUri: selection.sourceUri,
          sandboxZipPath: selection.sandboxZipPath,
          extractionDir: selection.extractionDir,
          error: LOCAL_IMPORT_ERROR_EXTRACTION_FAILED,
        })
        if (String((error as Error).message ?? '').includes('pdf_open_failed_3')) {
          throw new Error(LOCAL_IMPORT_PDF_PASSWORD_REQUIRED)
        }
        throw new Error(LOCAL_IMPORT_ERROR_EXTRACTION_FAILED)
      }

      extractionResult.importResult.comic.localImportOrigin = { kind: 'archive', sourceUris: [request.sourceUri] }
      if (isEpubArchivePath(request.sourceUri)) extractionResult.importResult.comic.localImportOrigin.epubOrderRevision = 1

      this.reportDebugEvent({
        step: LOCAL_ARCHIVE_DEBUG_STEP_IMPORT_SUCCEEDED,
        sourceUri: selection.sourceUri,
        sandboxZipPath: selection.sandboxZipPath,
        extractionDir: selection.extractionDir,
        comicId: extractionResult.importResult.comic.id,
        title: extractionResult.importResult.comic.title,
        pageCount: extractionResult.importResult.comic.pageCount,
      })
      return {
        sourceUri: selection.sourceUri,
        sandboxZipPath: selection.sandboxZipPath,
        extractionDir: selection.extractionDir,
        cacheRootDir: selection.cacheRootDir,
        status: 'succeeded',
        extractionResult,
      }
    } catch (error) {
      this.reportDebugEvent({
        step: LOCAL_ARCHIVE_DEBUG_STEP_IMPORT_FAILED,
        sourceUri: request.sourceUri,
        error: LOCAL_IMPORT_ERROR_IMPORT_FAILED,
      })
      if (String((error as Error).message ?? '') === LOCAL_IMPORT_PDF_PASSWORD_REQUIRED) throw error as Error
      throw new Error(LOCAL_IMPORT_ERROR_IMPORT_FAILED)
    }
  }

  /** Commit each selected archive before preparing the next one. One failed
   * file can neither hold back other books nor count as a successful import. */
  async pickAndImportArchives(context: common.UIAbilityContext,
    commit: (comic: Comic) => Promise<void>, onPicked?: () => void,
    confirm?: (count: number) => Promise<LocalArchiveImportChoice | undefined>): Promise<LocalArchiveImportBatchResult> {
    this.reportDebugEvent({
      step: LOCAL_ARCHIVE_DEBUG_STEP_PICKER_STARTED,
    })
    const uris = await pickArchiveUris(context)
    this.reportDebugEvent({
      step: LOCAL_ARCHIVE_DEBUG_STEP_PICKER_RETURNED,
      uriCount: uris.length,
    })
    const result: LocalArchiveImportBatchResult = { succeededCount: 0, failedCount: 0, passwordRequiredCount: 0 }
    if (uris.length === 0) return result
    const choice: LocalArchiveImportChoice | undefined = confirm === undefined ? {} : await confirm(uris.length)
    if (choice === undefined) return result
    onPicked?.()
    const storageBase = choice.importOriginal === undefined && uris.some((uri: string): boolean => !isComicZip(uri)) ?
      await writableImportBase(context) : context.filesDir
    for (const uri of uris) {
      this.reportDebugEvent({
        step: LOCAL_ARCHIVE_DEBUG_STEP_PICKER_RETURNED,
        sourceUri: uri,
      })
      let prepared: LocalArchiveImportResult | undefined
      try {
        if (choice.importOriginal !== undefined) {
          await choice.importOriginal(uri)
        } else {
          prepared = await this.importPickedArchive({ context, sourceUri: uri, storageBase })
          await commit(prepared.extractionResult.importResult.comic)
        }
        result.succeededCount += 1
      } catch (error) {
        result.failedCount += 1
        if (prepared !== undefined) await fs.rmdir(prepared.cacheRootDir).catch((): void => {})
        const message = String((error as Error).message ?? '')
        if (message === LOCAL_IMPORT_PDF_PASSWORD_REQUIRED || message.includes('pdf_open_failed_3')) {
          result.passwordRequiredCount += 1
        }
        if (message === 'linked_archive_permission') result.permissionFailureCount = (result.permissionFailureCount ?? 0) + 1
      }
    }
    return result
  }

  /** @throws 图片导入目录准备或复制失败时向调用者传播。 */
  async preparePickedImages(request: LocalImageImportRequest): Promise<LocalImageImportSelection> {
    const supportedSourceUris = request.sourceUris.filter((sourceUri: string) => isSupportedImagePath(sourceUri))
    const storageBase = request.storageBase ?? request.context.filesDir
    const paths = createManagedImportPaths(storageBase)
    const selection: LocalImageImportSelection = {
      sourceUris: request.sourceUris,
      copiedImages: [],
      cacheRootDir: paths.rootDir,
      extractionDir: paths.extractionDir,
    }
    this.reportDebugEvent({
      step: LOCAL_ARCHIVE_DEBUG_STEP_CACHE_PATHS,
      sourceUri: request.sourceUris.join(','),
      cacheRootDir: selection.cacheRootDir,
      extractionDir: selection.extractionDir,
    })
    await createManagedImportRoot(storageBase, selection.cacheRootDir)
    await fs.mkdir(selection.extractionDir, false)

    const usedFileNames = new Set<string>()
    for (const sourceUri of supportedSourceUris) {
      const fileName = createUniqueLocalImageFileName(sourceUri, usedFileNames)
      const sandboxPath = joinImportCachePath(selection.extractionDir, fileName)
      const selectionIndex = request.sourceUris.indexOf(sourceUri)
      this.reportDebugEvent({
        step: LOCAL_ARCHIVE_DEBUG_STEP_COPY_STARTED,
        sourceUri,
        extractionDir: selection.extractionDir,
      })
      try {
        await copyPickedImageUriToSandbox(sourceUri, sandboxPath)
        const stat = await fs.stat(sandboxPath)
        selection.copiedImages.push({
          sourceUri,
          sandboxPath,
          fileName,
          byteSize: stat.size,
          selectionIndex: selectionIndex < 0 ? undefined : selectionIndex,
        })
        this.reportDebugEvent({
          step: LOCAL_ARCHIVE_DEBUG_STEP_COPY_SUCCEEDED,
          sourceUri,
          extractionDir: selection.extractionDir,
        })
      } catch (error) {
        this.reportDebugEvent({
          step: LOCAL_ARCHIVE_DEBUG_STEP_COPY_FAILED,
          sourceUri,
          extractionDir: selection.extractionDir,
          error: LOCAL_IMPORT_ERROR_COPY_FAILED,
        })
        throw new Error(LOCAL_IMPORT_ERROR_COPY_FAILED)
      }
    }

    return selection
  }

  async importPickedImages(request: LocalImageImportRequest): Promise<LocalImageImportSucceededResult> {
    try {
      const selection = await this.preparePickedImages(request)
      const importCandidates: LocalImageImportCandidate[] = [...selection.copiedImages]
      request.sourceUris.forEach((sourceUri: string) => {
        if (!isSupportedImagePath(sourceUri)) {
          importCandidates.push({
            sourceUri,
            sandboxPath: sourceUri,
            fileName: getBaseName(sourceUri),
            selectionIndex: request.sourceUris.indexOf(sourceUri),
          })
        }
      })
      const importResult = buildComicFromLocalImages({
        sourcePath: selection.cacheRootDir,
        images: importCandidates,
        comicId: request.comicId,
        title: request.title ?? createLocalImageImportTitle(request.sourceUris),
        importedAt: request.importedAt,
      })
      importResult.comic.localImportOrigin = { kind: 'images', sourceUris: request.sourceUris.slice() }
      this.reportDebugEvent({
        step: LOCAL_ARCHIVE_DEBUG_STEP_IMPORT_SUCCEEDED,
        sourceUri: request.sourceUris.join(','),
        extractionDir: selection.extractionDir,
        comicId: importResult.comic.id,
        title: importResult.comic.title,
        pageCount: importResult.comic.pageCount,
      })
      console.info(`[Import] step=comic_built id=${importResult.comic.id} pages=${importResult.comic.pageCount}`)
      return {
        status: 'succeeded',
        sourceUris: selection.sourceUris,
        copiedImages: selection.copiedImages,
        extractionDir: selection.extractionDir,
        cacheRootDir: selection.cacheRootDir,
        importResult,
      }
    } catch (error) {
      this.reportDebugEvent({
        step: LOCAL_ARCHIVE_DEBUG_STEP_IMPORT_FAILED,
        sourceUri: request.sourceUris.join(','),
        error: LOCAL_IMPORT_ERROR_IMPORT_FAILED,
      })
      throw new Error(LOCAL_IMPORT_ERROR_IMPORT_FAILED)
    }
  }

  async pickAndImportImages(context: common.UIAbilityContext, maxSelectNumber: number = 300,
    onPicked?: () => void): Promise<LocalImageImportItemResult[]> {
    this.reportDebugEvent({
      step: LOCAL_ARCHIVE_DEBUG_STEP_PICKER_STARTED,
    })
    const uris = await pickImageUris(context, maxSelectNumber)
    console.info(`[Import] step=images_picked count=${uris.length}`)
    this.reportDebugEvent({
      step: LOCAL_ARCHIVE_DEBUG_STEP_PICKER_RETURNED,
      uriCount: uris.length,
    })
    if (uris.length === 0) {
      return []
    }
    onPicked?.()
    try {
      const storageBase = await writableImportBase(context)
      return [await this.importPickedImages({
        context,
        sourceUris: uris,
        storageBase,
      })]
    } catch (error) {
      return [{
        status: 'failed',
        sourceUris: uris,
        error: LOCAL_IMPORT_ERROR_IMAGE_IMPORT_FAILED,
      }]
    }
  }

  async pickAndScanFolders(context: common.UIAbilityContext, maxSelectNumber: number = 1,
    onPicked?: () => void): Promise<LocalFolderImportItemResult[]> {
    if (!canImportLocalLibraryFolder()) {
      console.info('[LocalFolderAccess] step=picker status=unsupported')
      return [{ status: 'failed', error: LOCAL_IMPORT_ERROR_FOLDER_PICKER_FAILED }]
    }
    this.reportDebugEvent({
      step: LOCAL_ARCHIVE_DEBUG_STEP_PICKER_STARTED,
    })
    let folderUris: string[]
    try {
      folderUris = await pickFolderUris(context, maxSelectNumber)
    } catch (error) {
      return [{
        status: 'failed',
        error: LOCAL_IMPORT_ERROR_FOLDER_PICKER_FAILED,
      }]
    }
    this.reportDebugEvent({
      step: LOCAL_ARCHIVE_DEBUG_STEP_PICKER_RETURNED,
      uriCount: folderUris.length,
    })
    if (folderUris.length > 0) onPicked?.()
    const results: LocalFolderImportItemResult[] = []
    for (const rootUri of folderUris) {
      this.reportDebugEvent({
        step: LOCAL_ARCHIVE_DEBUG_STEP_PICKER_RETURNED,
        sourceUri: rootUri,
      })
      try {
        // Folder pages retain the selected external URI. Save its read grant
        // while the picker grant is live; cold reader opens activate that grant.
        const access = await persistLocalLibraryFolderAccess(rootUri)
        console.info('[Import] step=folder_access status=' + access.status)
        if (access.status !== 'persisted' && access.status !== 'activated') {
          results.push({
            status: 'failed',
            rootUri,
            error: LOCAL_IMPORT_ERROR_FOLDER_ACCESS_FAILED,
          })
          continue
        }
        const scanStartedAt = Date.now()
        const scanResult = await scanPickedFolderUri(rootUri)
        DiagnosticLogger.info('local_import', 'folder_scan_complete',
          `entries=${scanResult.sourceEntryCount} works=${scanResult.series.length} elapsedMs=${Date.now() - scanStartedAt}`)
        results.push({
          status: 'succeeded',
          rootUri,
          scanResult,
        })
      } catch (error) {
        results.push({
          status: 'failed',
          rootUri,
          error: LOCAL_IMPORT_ERROR_FOLDER_SCAN_FAILED,
        })
      }
    }
    return results
  }

  async rescanPersistedFolder(rootUri: string): Promise<LocalFolderRuntimeRescanResult> {
    const access = await activateLocalLibraryFolderAccess(rootUri)
    if (access.status === 'not_persisted') {
      return { status: 'reselect_required' }
    }
    if (access.status !== 'activated' && access.status !== 'persisted') {
      return {
        status: 'failed',
        error: access.failureCode ?? LOCAL_IMPORT_ERROR_FOLDER_ACCESS_FAILED,
      }
    }
    try {
      return {
        status: 'succeeded',
        scanResult: await scanPickedFolderUri(rootUri),
      }
    } catch (_error) {
      return {
        status: 'failed',
        error: LOCAL_IMPORT_ERROR_FOLDER_SCAN_FAILED,
      }
    }
  }
}
