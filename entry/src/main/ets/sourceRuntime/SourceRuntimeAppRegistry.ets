import { SourcePresentation, normalizeSourcePresentation, resolveSourcePresentationText } from './SourcePresentation'
import { SourceChapterOrder } from './SourceChapterOrder'
import { SourcePrivateSessionHost } from './SourcePrivateSessionHost'
import { appSourceWebSessionStore, sourceSessionStorageIdentity, sourceWebPackageIdentity } from './SourceWebSessionStore'
import { SourceAuthenticationDescriptor } from './SourceAuthenticationDescriptor'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { writeAppTextFile } from '../model/AppFileTextPersistence'
import { BackupRestoreActivity } from '../model/BackupRestoreActivity'
import { bundleManager, common } from '@kit.AbilityKit'
import { buffer, taskpool, util } from '@kit.ArkTS'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'
import { fileIo as fs, ListFileOptions, picker } from '@kit.CoreFileKit'
import { AppStrings } from '../i18n/AppStrings'
import type { BackupRestoreItems } from '../model/BackupRestoreAttachments'
import {
  importLocalSourceArchive,
  readInstalledSourcePackageManifest,
  LocalSourcePackageManifest,
  normalizeSourceOperationCapabilityTokens,
  SOURCE_PACKAGE_MANIFEST_FILE,
  SOURCE_PACKAGE_WASM_FILE,
  SOURCE_REPO_PACKAGE_ICON_FILE,
  SOURCE_REPO_PACKAGE_ICON_MAX_BYTES,
  SOURCE_REPO_PACKAGE_WASM_FILE,
  isValidSourcePackageMinAppVersion,
  validateSourcePackageIconFile,
  sourcePackageIconMatchesFileName,
  isSourcePackageIconFileName,
  validateRestoredSourcePackage,
} from './SourcePackageImporter'
import {
  runRegisteredSourceRequestById,
  runRegisteredSourceRequestByIdAsync,
  runSourceOperationFromValidatedBytesAsync,
} from './SourceRuntimeService'
import { appSourceSettingsStore } from './SourceSettingsStore'
import { appSourceSettingObservationStore } from './SourceSettingObservationStore'
import { appSourceFilterPreferencesStore } from './SourceFilterPreferencesStore'
import { readSourceConfigurationSnapshot, restoreSourceConfigurationSnapshot,
  usesSourceConfigurationDatabase } from './SourceConfigurationDatabases'
import { SOURCE_FILTERS_PATH, SOURCE_SETTINGS_PATH } from './SourcePreferencePersistence'
import {
  SourceRuntimeRegistry,
  SourceRuntimeRegistryEntry,
  SourceRuntimeRegistryPersistedMetadata,
  sourceRuntimePackageIconPath,
  sourceRuntimePackageIconUri,
} from './SourceRuntimeRegistry'
import { connectLanguageState } from '../state/LanguageState'
import { normalizeSourceLocalizedNames, resolveSourceLocalizedName } from './SourceLocalizedNames'
import { SourceRuntimeStateBridge } from '../state/SourceRuntimeState'

const IMPORTED_SOURCE_ROUTE: string = 'app-local-source-package'
const APP_SOURCE_ROOT_NAME: string = 'source-runtime'
const APP_SOURCE_PACKAGES_DIR_NAME: string = 'packages'
const APP_SOURCE_METADATA_FILE_NAME: string = 'source-runtime-registry.json'
const SOURCE_ARCHIVE_SUFFIX_FILTER: string = 'Koma source packages(.koma, .koma-source, .koma-source.zip, .zip)|.koma,.koma-source,.koma-source.zip,.zip'

function compareSourcePackageVersions(left: string, right: string): number {
  const leftParts = left.split('.')
  const rightParts = right.split('.')
  for (let index = 0; index < 3; index += 1) {
    const leftValue = Number(leftParts[index])
    const rightValue = Number(rightParts[index])
    if (leftValue !== rightValue) {
      return leftValue > rightValue ? 1 : -1
    }
  }
  return 0
}

// A bundle upgrade starts a new process. Comparing each offer must not
// repeatedly call the bundle manager on the UI thread.
let sourcePackageAppVersion: string | undefined

export function isSourcePackageMinAppVersionSatisfied(minAppVersion: string | undefined): boolean {
  const required = minAppVersion ?? ''
  if (required.length === 0) {
    return true
  }
  if (!isValidSourcePackageMinAppVersion(required)) {
    return false
  }
  try {
    const current = sourcePackageAppVersion ??
      bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).versionName
    if (current.length > 0) sourcePackageAppVersion = current
    const prerelease = current.endsWith('-pre')
    const baseVersion = prerelease ? current.slice(0, -4) : current
    if (!isValidSourcePackageMinAppVersion(baseVersion) || baseVersion.length === 0) {
      return false
    }
    const comparison = compareSourcePackageVersions(baseVersion, required)
    return comparison > 0 || (comparison === 0 && !prerelease)
  } catch (_err) {
    return false
  }
}

export interface InstalledSourcePackage {
  id: string
  catalogOrigin?: string
  name: string
  localizedNames?: Record<string, string>
  presentation?: SourcePresentation
  version: string
  lang: string
  nsfw: boolean
  author: string
  description: string
  contentRating: string
  minAppVersion: string
  enabled: boolean
  status: string
  smokeStatus: string
  lastDiagnosticMessage: string
  capabilities: string[]
  icon?: string
}

export interface SourcePackageInstallResult {
  ok: boolean
  refreshFailed?: boolean
  id?: string
  name?: string
  reasonCode?: string
  requiredAppVersion?: string
}

export interface SourcePackageSmokeResult {
  ok: boolean
  id: string
  reasonCode?: string
  firstTitle?: string
}

export interface SourcePackageIconBackup {
  schemaVersion: number
  fileName: string
  base64: string
  byteCount: number
}

export interface SourcePackageBackupEntry {
  sourceId: string
  catalogOrigin?: string
  version: string
  enabled: boolean
  manifest: LocalSourcePackageManifest
  wasmBase64: string
  wasmByteCount: number
  iconResource?: SourcePackageIconBackup
  iconPngBase64?: string
  iconByteCount?: number
  presentationDescription?: string
  presentationIcon?: string
}

export interface SourcePackageRestoreResult {
  ok: boolean
  restoredCount: number
  reasonCode?: string
}

interface ValidatedSourcePackageBackup {
  manifest: LocalSourcePackageManifest
  wasmBytes: Uint8Array
  iconBytes?: Uint8Array
  iconFileName?: string
  sourceRepoLayout: boolean
}

interface SourcePackageBackupValidationResult {
  value?: ValidatedSourcePackageBackup
  reasonCode?: string
}

interface StagedSourcePackageBackup {
  sourceId: string
  manifest: LocalSourcePackageManifest
  wasmHash: string
  enabled: boolean
  presentationDescription?: string
  presentationIcon?: string
  catalogOrigin?: string
  packageDir: string
  archivePath: string
  manifestPath: string
  wasmPath: string
  iconPath?: string
}

interface SourceInfoCapabilityRequestArgs {}

interface SourceInfoCapabilityRequestSettings {}

interface SourceInfoCapabilityRequestHostHints {
  network: boolean
}

interface SourceInfoCapabilityRequest {
  type: string
  version: number
  requestId: string
  operation: string
  sourceId: string
  args: SourceInfoCapabilityRequestArgs
  settings: SourceInfoCapabilityRequestSettings
  hostHints: SourceInfoCapabilityRequestHostHints
}

export const appSourceRuntimeRegistry: SourceRuntimeRegistry = new SourceRuntimeRegistry()
let sourceRuntimeDiagnostics: SourcePackageSmokeResult[] = []

function getSourceRuntimeDiagnostic(id: string): SourcePackageSmokeResult | undefined {
  return sourceRuntimeDiagnostics.find((item: SourcePackageSmokeResult): boolean => item.id === id)
}

function setSourceRuntimeDiagnostic(result: SourcePackageSmokeResult): void {
  sourceRuntimeDiagnostics = sourceRuntimeDiagnostics.filter((item: SourcePackageSmokeResult): boolean => item.id !== result.id)
  sourceRuntimeDiagnostics.push(result)
}

function clearSourceRuntimeDiagnostic(id: string): void {
  sourceRuntimeDiagnostics = sourceRuntimeDiagnostics.filter((item: SourcePackageSmokeResult): boolean => item.id !== id)
}

function joinSourceRuntimePath(parent: string, child: string): string {
  const left = parent.replace(/\\/g, '/').replace(/\/+$/, '')
  const right = child.replace(/\\/g, '/').replace(/^\/+/, '')
  return left.length === 0 ? right : `${left}/${right}`
}

function appSourceRoot(context: common.Context): string {
  return joinSourceRuntimePath(context.filesDir, APP_SOURCE_ROOT_NAME)
}

function appSourcePackagesRoot(context: common.Context): string {
  return joinSourceRuntimePath(appSourceRoot(context), APP_SOURCE_PACKAGES_DIR_NAME)
}

function appSourceMetadataPath(context: common.Context): string {
  return joinSourceRuntimePath(appSourceRoot(context), APP_SOURCE_METADATA_FILE_NAME)
}

/** @throws 书源目录检查或创建失败时向调用者传播。 */
function ensureDirSync(path: string): void {
  if (fs.accessSync(path)) {
    return
  }
  fs.mkdirSync(path, true)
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

/** @throws 书源文件读取失败时向调用者传播。 */
function readBytesSync(path: string): Uint8Array {
  let file: fs.File | undefined = undefined
  try {
    file = fs.openSync(path, fs.OpenMode.READ_ONLY)
    const stat = fs.statSync(file.fd)
    const buffer = new ArrayBuffer(stat.size)
    let read = fs.readSync(file.fd, buffer)
    // A short read is not a complete source package or icon.
    if (read < 0 || read > stat.size || (read === 0 && stat.size > 0)) {
      throw new Error('source_file_read_incomplete')
    }
    while (read < stat.size) {
      const chunk = new ArrayBuffer(Math.min(128 * 1024, stat.size - read))
      const count = fs.readSync(file.fd, chunk)
      if (count <= 0 || count > chunk.byteLength) throw new Error('source_file_read_incomplete')
      new Uint8Array(buffer, read, count).set(new Uint8Array(chunk, 0, count))
      read += count
    }
    return new Uint8Array(buffer)
  } finally {
    closeFileQuietly(file)
  }
}

function bytesToExactArrayBuffer(bytes: Uint8Array): ArrayBuffer {
  const exact = new Uint8Array(bytes.byteLength)
  exact.set(bytes)
  return exact.buffer
}

/** @throws 书源文件写入失败或不完整时向调用者传播。 */
function writeBytesSync(path: string, bytes: Uint8Array): void {
  let file: fs.File | undefined = undefined
  try {
    file = fs.openSync(path, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    const data = bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength ?
      bytes.buffer as ArrayBuffer : bytesToExactArrayBuffer(bytes)
    if (fs.writeSync(file.fd, data) !== data.byteLength) throw new Error('source_package_write_incomplete')
  } finally {
    closeFileQuietly(file)
  }
}

/** @throws 书源文本文件写入失败时向调用者传播。 */
function writeTextSync(path: string, payload: string): void {
  let file: fs.File | undefined = undefined
  try {
    file = fs.openSync(path, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    fs.writeSync(file.fd, payload, { encoding: 'utf-8' })
  } finally {
    closeFileQuietly(file)
  }
}

function compareDeepestPathFirst(left: string, right: string): number {
  const leftDepth = left.split('/').length
  const rightDepth = right.split('/').length
  if (leftDepth !== rightDepth) {
    return rightDepth - leftDepth
  }
  return right.localeCompare(left)
}

async function pathExists(path: string): Promise<boolean> {
  try {
    return await fs.access(path)
  } catch (_err) {
    return false
  }
}

/** @throws 路径越界或书源包清理失败时向调用者传播。 */
async function removeAppSourcePackageDir(context: common.UIAbilityContext, packageDir: string): Promise<void> {
  const packagesRoot = appSourcePackagesRoot(context)
  const normalizedRoot = packagesRoot.replace(/\\/g, '/').replace(/\/+$/, '')
  const normalizedPackage = packageDir.replace(/\\/g, '/').replace(/\/+$/, '')
  if (normalizedPackage.length === 0 || normalizedPackage === normalizedRoot || !normalizedPackage.startsWith(`${normalizedRoot}/`)) {
    throw new Error('refuse_remove_outside_source_package_dir')
  }
  if (!(await pathExists(normalizedPackage))) {
    return
  }
  const options: ListFileOptions = {
    recursion: true,
    listNum: 0,
  }
  const entries = (await fs.listFile(normalizedPackage, options))
    .map((entry: string): string => entry.replace(/\\/g, '/').replace(/^\/+/, '').replace(/\/+$/, ''))
    .filter((entry: string): boolean => entry.length > 0 && entry.indexOf('..') < 0)
    .sort(compareDeepestPathFirst)
  for (let index = 0; index < entries.length; index += 1) {
    const entryPath = joinSourceRuntimePath(normalizedPackage, entries[index])
    const stat = await fs.stat(entryPath)
    if (stat.isDirectory()) {
      await fs.rmdir(entryPath)
    } else {
      await fs.unlink(entryPath)
    }
  }
  await fs.rmdir(normalizedPackage)
}

/** @throws 选中文件打开或复制失败时向导入流程传播。 */
async function copyPickedArchiveUriToSandbox(sourceUri: string, sandboxPath: string): Promise<void> {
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

function sourceArchiveSandboxFileName(sourceUri: string): string {
  const withoutFragment = sourceUri.split('#')[0]
  const withoutQuery = withoutFragment.split('?')[0]
  const leaf = withoutQuery.split('/').pop() ?? ''
  const sanitized = leaf
    .replace(/%20/g, ' ')
    .replace(/[^A-Za-z0-9._ -]/g, '_')
    .replace(/\s+/g, '-')
    .replace(/^-+|-+$/g, '')
  const candidate = sanitized.length > 0 ? sanitized : 'source-package'
  const lower = candidate.toLowerCase()
  if (lower.endsWith('.koma-source.zip') || lower.endsWith('.zip')) {
    return candidate
  }
  if (lower.endsWith('.koma') || lower.endsWith('.koma-source')) {
    return candidate + '.zip'
  }
  return 'source-package.zip'
}

function sourceInfoCapabilityToken(key: string): string | undefined {
  switch (key) {
    case 'sourceInfo':
    case 'source_info':
      return 'sourceInfo'
    case 'search':
      return 'search'
    case 'mangaDetail':
    case 'get_manga':
    case 'detail':
      return 'detail'
    case 'chapters':
    case 'get_chapters':
      return 'chapters'
    case 'pages':
    case 'get_pages':
      return 'pages'
    case 'listings':
    case 'get_listings':
      return 'listings'
    case 'mangaList':
    case 'get_manga_list':
      return 'mangaList'
    case 'home':
    case 'get_home':
      return 'home'
    case 'filters':
    case 'get_filters':
      return 'filters'
    case 'settings':
    case 'get_settings':
      return 'settings'
    case 'imageRequest':
    case 'get_image_request':
    case 'image_request':
    case 'modify_image_request':
      return 'imageRequest'
    default:
      return undefined
  }
}

async function detectSourceRuntimeCapabilities(sourceId: string, wasmBytes: Uint8Array): Promise<string[] | undefined> {
  const args: SourceInfoCapabilityRequestArgs = {}
  const settings: SourceInfoCapabilityRequestSettings = {}
  const hostHints: SourceInfoCapabilityRequestHostHints = { network: false }
  const request: SourceInfoCapabilityRequest = {
    type: 'request',
    version: 1,
    requestId: `source-info-${Date.now()}`,
    operation: 'source_info',
    sourceId,
    args,
    settings,
    hostHints,
  }
  try {
    const response = await runSourceOperationFromValidatedBytesAsync(JSON.stringify(request), wasmBytes)
    if (response.ok !== true || response.operation !== 'source_info') {
      return undefined
    }
    const data = response.data as Record<string, Object> | undefined
    const capabilities = data?.['capabilities'] as Record<string, Object> | undefined
    if (capabilities === undefined || capabilities === null || Array.isArray(capabilities) || typeof capabilities !== 'object') {
      return undefined
    }
    const tokens: string[] = ['sourceInfo']
    Object.keys(capabilities).forEach((key: string) => {
      if (capabilities[key] !== true) {
        return
      }
      const token = sourceInfoCapabilityToken(key)
      if (token !== undefined && tokens.indexOf(token) < 0) {
        tokens.push(token)
      }
    })
    return tokens.length > 1 ? tokens : undefined
  } catch (_error) {
    return undefined
  }
}

function sourceManagerSmokeSourceInfoRequest(id: string): string {
  const args: SourceInfoCapabilityRequestArgs = {}
  const settings: SourceInfoCapabilityRequestSettings = {}
  const hostHints: SourceInfoCapabilityRequestHostHints = { network: false }
  const request: SourceInfoCapabilityRequest = {
    type: 'request',
    version: 1,
    requestId: `source-manager-source-info-smoke-${Date.now()}`,
    operation: 'source_info',
    sourceId: id,
    args,
    settings,
    hostHints,
  }
  return JSON.stringify(request)
}

function sourceManagerSmokeFixtureSearchRequest(id: string): string {
  return `{"type":"request","version":1,"requestId":"source-manager-fixture-smoke-${Date.now()}","operation":"search","sourceId":"${id}","args":{"query":"fixture","page":{"cursor":null,"limit":20}},"settings":{},"hostHints":{"network":false}}`
}

function sourcePackageFromEntry(entry: SourceRuntimeRegistryEntry): InstalledSourcePackage {
  const diagnostic = getSourceRuntimeDiagnostic(entry.sourceId)
  return {
    id: entry.sourceId,
    catalogOrigin: entry.catalogOrigin,
    name: entry.manifestName,
    localizedNames: normalizeSourceLocalizedNames(entry.localizedNames),
    presentation: normalizeSourcePresentation(entry.presentation),
    version: entry.manifestVersion,
    lang: entry.language,
    nsfw: entry.nsfw,
    author: entry.packageAuthor,
    description: entry.packageDescription,
    contentRating: entry.packageContentRating,
    minAppVersion: entry.packageMinAppVersion,
    enabled: entry.enabled,
    status: entry.importStatus,
    smokeStatus: diagnostic === undefined ? AppStrings.get('source_pkg_not_run') : (diagnostic.ok ? 'PASS' : 'FAIL'),
    lastDiagnosticMessage: diagnostic === undefined ? '' : (diagnostic.reasonCode ?? 'ok'),
    capabilities: entry.capabilities,
    icon: sourceRuntimePackageIconUri(entry),
  }
}

function sourcePackageIconBytes(entry: SourceRuntimeRegistryEntry): Uint8Array | undefined {
  const iconPath = sourceRuntimePackageIconPath(entry)
  if (iconPath === undefined) {
    return undefined
  }
  try {
    const bytes = readBytesSync(iconPath)
    const name = iconPath.substring(iconPath.lastIndexOf('/') + 1)
    return sourcePackageIconMatchesFileName(bytes, name) ? bytes : undefined
  } catch (_err) {
    return undefined
  }
}

function restoredSourcePackageIconBytes(sourcePackage: SourcePackageBackupEntry): Uint8Array | undefined {
  const resource = sourcePackage.iconResource
  if (resource !== undefined && (sourcePackage.iconPngBase64 !== undefined || sourcePackage.iconByteCount !== undefined)) {
    return undefined
  }
  if (resource !== undefined && (resource === null || typeof resource !== 'object' ||
    resource.schemaVersion !== 1 || typeof resource.fileName !== 'string' ||
    !isSourcePackageIconFileName(resource.fileName))) return undefined
  const encoded = resource === undefined ? sourcePackage.iconPngBase64 : resource.base64
  const byteCount = resource === undefined ? sourcePackage.iconByteCount : resource.byteCount
  const fileName = resource === undefined ? SOURCE_REPO_PACKAGE_ICON_FILE : resource.fileName
  if (encoded === undefined && byteCount === undefined) return undefined
  if (typeof encoded !== 'string' || typeof byteCount !== 'number' || !Number.isInteger(byteCount) || byteCount <= 0) {
    return undefined
  }
  const maxEncodedLength = Math.ceil(SOURCE_REPO_PACKAGE_ICON_MAX_BYTES / 3) * 4 + 4
  if (byteCount > SOURCE_REPO_PACKAGE_ICON_MAX_BYTES || encoded.length > maxEncodedLength) return undefined
  try {
    const bytes = base64ToBytes(encoded)
    return bytes.byteLength === byteCount && sourcePackageIconMatchesFileName(bytes, fileName) ? bytes : undefined
  } catch (_err) {
    return undefined
  }
}

function validateSourcePackageBackupPayload(
  sourcePackage: SourcePackageBackupEntry,
): SourcePackageBackupValidationResult {
  if (sourcePackage === undefined || sourcePackage === null || typeof sourcePackage !== 'object' ||
    typeof sourcePackage.sourceId !== 'string' ||
    typeof sourcePackage.version !== 'string' ||
    typeof sourcePackage.enabled !== 'boolean' ||
    (sourcePackage.catalogOrigin !== undefined && typeof sourcePackage.catalogOrigin !== 'string') ||
    typeof sourcePackage.wasmBase64 !== 'string' ||
    typeof sourcePackage.wasmByteCount !== 'number' ||
    !Number.isInteger(sourcePackage.wasmByteCount) || sourcePackage.wasmByteCount <= 0) {
    return { reasonCode: 'invalid_source_package_backup' }
  }

  const manifest = sourcePackage.manifest
  if (manifest === undefined || manifest === null || Array.isArray(manifest) || typeof manifest !== 'object' ||
    manifest.package === undefined || manifest.runtime === undefined ||
    manifest.permissions === undefined || manifest.contentPolicy === undefined ||
    typeof manifest.package.id !== 'string' || typeof manifest.package.version !== 'string') {
    return { reasonCode: 'invalid_source_package_manifest' }
  }
  if (manifest.package.id !== sourcePackage.sourceId || manifest.package.version !== sourcePackage.version) {
    return { reasonCode: 'source_package_identity_mismatch' }
  }

  const hasIconPayload = sourcePackage.iconResource !== undefined ||
    sourcePackage.iconPngBase64 !== undefined || sourcePackage.iconByteCount !== undefined
  const iconBytes = restoredSourcePackageIconBytes(sourcePackage)
  if (hasIconPayload && iconBytes === undefined) {
    return { reasonCode: 'invalid_icon' }
  }

  let wasmBytes: Uint8Array
  try {
    wasmBytes = base64ToBytes(sourcePackage.wasmBase64)
  } catch (_err) {
    return { reasonCode: 'invalid_source_package_backup' }
  }
  if (wasmBytes.byteLength !== sourcePackage.wasmByteCount) {
    return { reasonCode: 'source_package_byte_count_mismatch' }
  }

  let validationReason: string | undefined
  try {
    validationReason = validateRestoredSourcePackage(manifest, wasmBytes)
  } catch (_err) {
    return { reasonCode: 'invalid_source_package_manifest' }
  }
  if (validationReason !== undefined) {
    return { reasonCode: validationReason }
  }
  if (!isSourcePackageMinAppVersionSatisfied(manifest.package.minAppVersion)) {
    return { reasonCode: 'app_version_unsupported' }
  }

  const sourceRepoLayout = manifest.runtime.wasmPath === SOURCE_REPO_PACKAGE_WASM_FILE
  if (iconBytes !== undefined && !sourceRepoLayout) {
    return { reasonCode: 'invalid_icon' }
  }
  return {
    value: {
      manifest,
      wasmBytes,
      iconBytes,
      iconFileName: iconBytes === undefined ? undefined :
        (sourcePackage.iconResource === undefined ? SOURCE_REPO_PACKAGE_ICON_FILE : sourcePackage.iconResource.fileName),
      sourceRepoLayout,
    },
  }
}

async function removeStagedSourcePackageBackups(
  context: common.UIAbilityContext,
  packages: StagedSourcePackageBackup[],
): Promise<void> {
  for (let index = 0; index < packages.length; index += 1) {
    try {
      await removeAppSourcePackageDir(context, packages[index].packageDir)
    } catch (_err) {
    }
  }
}

function manifestWasmPathFromRegistryEntry(entry: SourceRuntimeRegistryEntry): string {
  const wasmPath = entry.wasmPath ?? ''
  if (wasmPath.endsWith(SOURCE_REPO_PACKAGE_WASM_FILE)) {
    return SOURCE_REPO_PACKAGE_WASM_FILE
  }
  return SOURCE_PACKAGE_WASM_FILE
}

/** @throws 源包摘要计算失败时向备份或注册表恢复流程传播。 */
function manifestFromRegistryEntry(entry: SourceRuntimeRegistryEntry): LocalSourcePackageManifest {
  return {
    schemaVersion: 1,
    package: {
      id: entry.manifestId,
      name: entry.manifestName,
      localizedNames: normalizeSourceLocalizedNames(entry.localizedNames),
      presentation: normalizeSourcePresentation(entry.presentation),
      chapterOrder: entry.chapterOrder,
      version: entry.manifestVersion,
      language: entry.language,
      type: entry.type,
      nsfw: entry.nsfw,
      homepage: entry.packageHomepage,
      author: entry.packageAuthor,
      description: entry.packageDescription,
      contentRating: entry.packageContentRating,
      minAppVersion: entry.packageMinAppVersion,
      mihonImport: entry.mihonImport,
      comments: entry.comments,
    },
    runtime: {
      abi: 'koma-source-abi-v0.1',
      hostAbi: 'koma-host-v0.1',
      wasmPath: manifestWasmPathFromRegistryEntry(entry),
      wasmSha256: sha256Hex(entry.wasmBytes),
      wasmSizeBytes: entry.wasmByteCount,
      maxWasmBytes: entry.wasmByteCount,
    },
    permissions: {
      network: false,
      hostImports: [],
      webSessionOrigins: entry.webSessionOrigins ?? [],
      authentication: entry.authentication,
      requiredImageDecodes: entry.requiredImageDecodes,
      requestLimits: entry.requestLimits,
      websitePolicy: entry.websitePolicy,
    },
    operationCapabilities: normalizeSourceOperationCapabilityTokens(entry.capabilities),
    contentPolicy: {
      publicIndex: false,
      marketplace: false,
      builtInSource: false,
      remoteInstall: false,
    },
  }
}

/** @throws 旧注册表项重建失败时向源包恢复或安装流程传播。 */
function restoreRuntimeRegistryEntry(entry: SourceRuntimeRegistryEntry | undefined, insertionIndex?: number): void {
  if (entry === undefined) {
    return
  }
  if (appSourceRuntimeRegistry.lookup(entry.sourceId).ok) {
    return
  }
  appSourceRuntimeRegistry.register({
    sourceId: entry.sourceId,
    route: entry.route,
    importStatus: entry.importStatus,
    manifest: manifestFromRegistryEntry(entry),
    wasmBytes: entry.wasmBytes,
    hashOk: entry.hashOk,
    network: entry.network,
    enabled: entry.enabled,
    capabilities: entry.capabilities,
    manifestPath: entry.manifestPath,
    packageManifestUnavailable: entry.packageManifestUnavailable,
    wasmPath: entry.wasmPath,
    archivePath: entry.archivePath,
    packageIconPath: entry.packageIconPath,
    catalogOrigin: entry.catalogOrigin,
    sessionStorageIdentity: entry.sessionStorageIdentity,
    presentationDescription: entry.presentationDescription,
    presentationIcon: entry.presentationIcon,
  }, insertionIndex)
}

/** @throws 字节编码失败时向调用者传播。 */
function bytesToBase64(bytes: Uint8Array): string {
  return buffer.from(bytesToExactArrayBuffer(bytes)).toString('base64')
}

function base64ToBytes(payload: string): Uint8Array {
  const helper = new util.Base64Helper()
  return helper.decodeSync(payload)
}

/** @throws 摘要计算失败时向调用者传播，不生成替代校验值。 */
function sha256Hex(bytes: Uint8Array): string {
  const md = cryptoFramework.createMd('SHA256')
  md.updateSync({ data: bytes })
  const digest = md.digestSync().data
  let result = ''
  for (let index = 0; index < digest.length; index += 1) {
    result += digest[index].toString(16).padStart(2, '0')
  }
  return result
}

/** @throws 注册表持久化失败时交由导入、删除或设置流程回滚。 */
function persistInstalledSources(context: common.UIAbilityContext, excludedSourceId?: string): void {
  const persist = appSourceRuntimeRegistry.persistImportedToAppLocalMetadata(
    appSourceMetadataPath(context), excludedSourceId)
  if (!persist.ok) {
    throw new Error(persist.reasonCode ?? 'source_registry_persist_failed')
  }
}

/** @throws 所选书源包的序列化失败时向备份流程传播。 */
export function exportInstalledSourcePackages(entries: SourceRuntimeRegistryEntry[] =
  appSourceRuntimeRegistry.list()): SourcePackageBackupEntry[] {
  const packages: SourcePackageBackupEntry[] = []
  for (let index = 0; index < entries.length; index += 1) {
    const entry = entries[index]
    if (entry.importStatus !== 'imported') {
      continue
    }
    if (entry.packageManifestUnavailable === true) {
      DiagnosticLogger.warn('source_package', 'backup_package_skipped', 'reason=source_manifest_unavailable')
      continue
    }
    const iconBytes = sourcePackageIconBytes(entry)
    const sourcePackage: SourcePackageBackupEntry = {
      sourceId: entry.sourceId,
      catalogOrigin: entry.catalogOrigin,
      version: entry.manifestVersion,
      enabled: entry.enabled,
      manifest: manifestFromRegistryEntry(entry),
      wasmBase64: bytesToBase64(entry.wasmBytes),
      wasmByteCount: entry.wasmByteCount,
      presentationDescription: entry.presentationDescription,
      presentationIcon: entry.presentationIcon,
    }
    if (iconBytes !== undefined) {
      const iconPath = sourceRuntimePackageIconPath(entry)!
      const fileName = iconPath.substring(iconPath.lastIndexOf('/') + 1)
      if (fileName === SOURCE_REPO_PACKAGE_ICON_FILE) {
        sourcePackage.iconPngBase64 = bytesToBase64(iconBytes)
        sourcePackage.iconByteCount = iconBytes.byteLength
      } else {
        sourcePackage.iconResource = { schemaVersion: 1, fileName, base64: bytesToBase64(iconBytes), byteCount: iconBytes.byteLength }
      }
    }
    packages.push(sourcePackage)
  }
  return packages
}

export interface SourcePackageRestorePreparation {
  ok: boolean
  plan?: PreparedSourcePackageRestore
  reasonCode?: string
}

/** Owns only the new staged directories until the whole backup is ready. */
export class PreparedSourcePackageRestore {
  private consumed: boolean = false
  private context: common.UIAbilityContext
  private stagedPackages: StagedSourcePackageBackup[]

  constructor(context: common.UIAbilityContext, stagedPackages: StagedSourcePackageBackup[]) {
    this.context = context
    this.stagedPackages = stagedPackages
  }

  /** @throws 注册表恢复失败时向备份恢复流程传播。 */
  async commit(retainReplacedDirectories: boolean = false): Promise<SourcePackageRestoreResult> {
    if (this.consumed) return { ok: false, restoredCount: 0, reasonCode: 'restore_plan_consumed' }
    this.consumed = true
    return commitStagedSourcePackages(this.context, this.stagedPackages, retainReplacedDirectories)
  }

  async discard(): Promise<void> {
    if (this.consumed) return
    this.consumed = true
    await removeStagedSourcePackageBackups(this.context, this.stagedPackages)
  }
}

/** @throws 暂存或注册表恢复失败时向调用方传播。 */
export async function restoreSourcePackagesFromBackup(
  context: common.UIAbilityContext,
  packages: SourcePackageBackupEntry[],
): Promise<SourcePackageRestoreResult> {
  return BackupRestoreActivity.runWrite(async (): Promise<SourcePackageRestoreResult> => {
    const prepared = await prepareSourcePackagesFromBackup(context, packages)
    if (!prepared.ok || prepared.plan === undefined) {
      return { ok: false, restoredCount: 0, reasonCode: prepared.reasonCode ?? 'restore_failed' }
    }
    return prepared.plan.commit()
  })
}

/** @throws 暂存目录准备或清理失败时向恢复流程传播；单包校验失败返回失败结果。 */
export async function prepareSourcePackagesFromBackup(
  context: common.UIAbilityContext,
  packages: SourcePackageBackupEntry[],
  items?: BackupRestoreItems<SourcePackageBackupEntry>,
  restoreDirectory?: string,
): Promise<SourcePackageRestorePreparation> {
  if (!Array.isArray(packages)) return { ok: false, reasonCode: 'invalid_source_package_backup' }
  ensureDirSync(appSourceRoot(context))
  ensureDirSync(appSourcePackagesRoot(context))
  // Validate and stage one item at a time. Keep live packages untouched until
  // every replacement passes validation, while releasing each encoded payload.
  const stagedPackages: StagedSourcePackageBackup[] = []
  const sourceIds = new Set<string>()
  const restoreRunId = Date.now()
  const count = items?.count ?? packages.length
  if (count > 0 && restoreDirectory !== undefined) ensureDirSync(restoreDirectory)
  for (let index = 0; index < count; index += 1) {
    const packageDir = restoreDirectory === undefined ?
      joinSourceRuntimePath(appSourcePackagesRoot(context), `backup-${restoreRunId}-${index}`) :
      joinSourceRuntimePath(restoreDirectory, String(index))
    try {
      const sourcePackage = items === undefined ? packages[index] : await items.read(index)
      const validation = validateSourcePackageBackupPayload(sourcePackage)
      const validated = validation.value
      if (validated === undefined || sourceIds.has(sourcePackage.sourceId.trim())) {
        await removeStagedSourcePackageBackups(context, stagedPackages)
        return { ok: false, reasonCode: validation.reasonCode ?? 'invalid_source_package_backup' }
      }
      sourceIds.add(sourcePackage.sourceId.trim())
      const manifest = validated.manifest
      const archivePath = joinSourceRuntimePath(packageDir, 'backup-source-package.json')
      const importedRoot = joinSourceRuntimePath(packageDir, 'package')
      // Restore the normalized host manifest alongside its verified runtime.
      const manifestPath = joinSourceRuntimePath(importedRoot, SOURCE_PACKAGE_MANIFEST_FILE)
      const wasmPath = joinSourceRuntimePath(importedRoot, manifest.runtime.wasmPath)
      const iconPath = validated.sourceRepoLayout && validated.iconBytes !== undefined ?
        joinSourceRuntimePath(importedRoot, validated.iconFileName!) : undefined
      ensureDirSync(packageDir)
      ensureDirSync(importedRoot)
      writeTextSync(archivePath, JSON.stringify({
        sourceId: sourcePackage.sourceId,
        version: sourcePackage.version,
        restoredAt: restoreRunId,
      }))
      writeTextSync(manifestPath, JSON.stringify(manifest))
      writeBytesSync(wasmPath, validated.wasmBytes)
      if (validated.iconBytes !== undefined && iconPath !== undefined) {
        writeBytesSync(iconPath, validated.iconBytes)
        if (!await validateSourcePackageIconFile(iconPath)) {
          await removeStagedSourcePackageBackups(context, stagedPackages)
          try {
            await removeAppSourcePackageDir(context, packageDir)
          } catch (_err) {
          }
          return { ok: false, reasonCode: 'invalid_icon' }
        }
      }
      stagedPackages.push({
        sourceId: sourcePackage.sourceId,
        enabled: sourcePackage.enabled,
        presentationDescription: sourcePackage.presentationDescription,
        presentationIcon: sourcePackage.presentationIcon,
        catalogOrigin: sourcePackage.catalogOrigin,
        manifest,
        wasmHash: manifest.runtime.wasmSha256 || sha256Hex(validated.wasmBytes),
        packageDir,
        archivePath,
        manifestPath,
        wasmPath,
        iconPath,
      })
    } catch (_err) {
      await removeStagedSourcePackageBackups(context, stagedPackages)
      try {
        await removeAppSourcePackageDir(context, packageDir)
      } catch (_cleanupErr) {
      }
      return { ok: false, reasonCode: 'invalid_source_package_backup' }
    }
  }

  return { ok: true, plan: new PreparedSourcePackageRestore(context, stagedPackages) }
}

/** @throws 提交失败后旧注册表恢复异常时向备份恢复流程传播。 */
async function commitStagedSourcePackages(
  context: common.UIAbilityContext,
  stagedPackages: StagedSourcePackageBackup[],
  retainReplacedDirectories: boolean = false,
): Promise<SourcePackageRestoreResult> {
  // Keep old package directories until the new registry is persisted so a
  // failed replacement can restore the previous in-memory entries.
  const previousEntries: SourceRuntimeRegistryEntry[] = []
  const registeredSourceIds: string[] = []
  let restoreFailureReason: string | undefined
  for (let index = 0; index < stagedPackages.length; index += 1) {
    const staged = stagedPackages[index]
    const sourceId = staged.sourceId
    let bytes: Uint8Array
    try {
      const installed = appSourceRuntimeRegistry.lookup(sourceId).entry?.wasmBytes
      const same = installed !== undefined && installed.byteLength === staged.manifest.runtime.wasmSizeBytes &&
        sha256Hex(installed) === staged.wasmHash
      bytes = same ? installed! : readBytesSync(staged.wasmPath)
      if (!same && (bytes.byteLength !== staged.manifest.runtime.wasmSizeBytes || sha256Hex(bytes) !== staged.wasmHash)) {
        throw new Error('source_package_staging_changed')
      }
    } catch (_error) {
      restoreFailureReason = 'source_package_staging_unreadable'
      break
    }
    const existing = appSourceRuntimeRegistry.remove(sourceId)
    if (existing !== undefined) {
      previousEntries.push(existing)
    }
    const registered = appSourceRuntimeRegistry.register({
      sourceId,
      route: IMPORTED_SOURCE_ROUTE,
      importStatus: 'imported',
      manifest: staged.manifest,
      wasmBytes: bytes,
      hashOk: true,
      network: false,
      enabled: staged.enabled,
      capabilities: staged.manifest.operationCapabilities,
      presentationDescription: staged.presentationDescription,
      presentationIcon: staged.presentationIcon,
      catalogOrigin: staged.catalogOrigin,
      manifestPath: staged.manifestPath,
      wasmPath: staged.wasmPath,
      archivePath: staged.archivePath,
      packageIconPath: staged.iconPath,
    })
    if (!registered.ok) {
      restoreFailureReason = registered.reasonCode ?? 'source_package_register_failed'
      break
    }
    registeredSourceIds.push(sourceId)
  }

  if (restoreFailureReason !== undefined) {
    for (let index = 0; index < registeredSourceIds.length; index += 1) {
      appSourceRuntimeRegistry.remove(registeredSourceIds[index])
    }
    for (let index = 0; index < previousEntries.length; index += 1) {
      restoreRuntimeRegistryEntry(previousEntries[index])
    }
    await removeStagedSourcePackageBackups(context, stagedPackages)
    return { ok: false, restoredCount: 0, reasonCode: restoreFailureReason }
  }

  try {
    persistInstalledSources(context)
  } catch (_err) {
    for (let index = 0; index < registeredSourceIds.length; index += 1) {
      appSourceRuntimeRegistry.remove(registeredSourceIds[index])
    }
    for (let index = 0; index < previousEntries.length; index += 1) {
      restoreRuntimeRegistryEntry(previousEntries[index])
    }
    try {
      persistInstalledSources(context)
    } catch (_restoreErr) {
    }
    await removeStagedSourcePackageBackups(context, stagedPackages)
    return { ok: false, restoredCount: 0, reasonCode: 'source_registry_persist_failed' }
  }

  for (let index = 0; !retainReplacedDirectories && index < previousEntries.length; index += 1) {
    const archivePath = previousEntries[index].archivePath
    if (archivePath === undefined) {
      continue
    }
    const existingDir = archivePath.replace(/\\/g, '/').replace(/\/[^/]*$/, '')
    try {
      await removeAppSourcePackageDir(context, existingDir)
    } catch (_err) {
    }
  }

  const restoredCount = stagedPackages.length
  // A backup restore publishes source changes after its enclosing checkpoint commits.
  if (!retainReplacedDirectories && restoredCount > 0) {
    SourceRuntimeStateBridge.notifyChanged()
  }
  return { ok: true, restoredCount }
}

// `metadata_missing` is the expected fresh-install state. Other reload failures
// are returned so an interactive caller can report that it kept stale data.
export function reloadInstalledSourcePackages(context: common.Context): boolean {
  ensureDirSync(appSourceRoot(context))
  ensureDirSync(appSourcePackagesRoot(context))
  const reloaded = SourceRuntimeRegistry.reloadFromAppLocalMetadata(appSourceMetadataPath(context))
  if (!reloaded.ok) {
    return reloaded.reasonCode === 'metadata_missing'
  }
  return publishInstalledSourcePackages(reloaded.registry.list())
}

function publishInstalledSourcePackages(entries: SourceRuntimeRegistryEntry[]): boolean {
  let changed: boolean = false
  let allRegistered: boolean = true
  for (let index = 0; index < entries.length; index += 1) {
    const entry = entries[index]
    if (!isSourcePackageMinAppVersionSatisfied(entry.packageMinAppVersion)) {
      allRegistered = false
      continue
    }
    const existing = appSourceRuntimeRegistry.lookup(entry.sourceId).entry
    if (existing !== undefined) {
      const unchanged = existing.importStatus === entry.importStatus &&
        existing.manifestVersion === entry.manifestVersion &&
        existing.chapterOrder === entry.chapterOrder &&
        JSON.stringify(existing.presentation) === JSON.stringify(entry.presentation) &&
        JSON.stringify(normalizeSourceLocalizedNames(existing.localizedNames)) ===
          JSON.stringify(normalizeSourceLocalizedNames(entry.localizedNames)) &&
        existing.wasmByteCount === entry.wasmByteCount &&
        existing.wasmPath === entry.wasmPath &&
        existing.manifestPath === entry.manifestPath &&
        (existing.packageManifestUnavailable === true) === (entry.packageManifestUnavailable === true) &&
        existing.packageIconPath === entry.packageIconPath &&
        existing.packageHomepage === entry.packageHomepage &&
        existing.packageAuthor === entry.packageAuthor &&
        existing.packageDescription === entry.packageDescription &&
        existing.packageContentRating === entry.packageContentRating &&
        existing.packageMinAppVersion === entry.packageMinAppVersion &&
        JSON.stringify(existing.webSessionOrigins ?? []) === JSON.stringify(entry.webSessionOrigins ?? []) &&
        JSON.stringify(existing.authentication) === JSON.stringify(entry.authentication) &&
        JSON.stringify(existing.requiredImageDecodes) === JSON.stringify(entry.requiredImageDecodes) &&
        JSON.stringify(existing.requestLimits) === JSON.stringify(entry.requestLimits) &&
        JSON.stringify(existing.websitePolicy) === JSON.stringify(entry.websitePolicy) &&
        JSON.stringify(existing.comments) === JSON.stringify(entry.comments)
      if (unchanged) {
        continue
      }
      if (appSourceRuntimeRegistry.remove(entry.sourceId) !== undefined) {
        changed = true
      }
    }
    const registered = appSourceRuntimeRegistry.register({
      sourceId: entry.sourceId,
      route: entry.route,
      importStatus: entry.importStatus,
      manifest: {
        schemaVersion: 1,
        package: {
          id: entry.manifestId,
          name: entry.manifestName,
          localizedNames: normalizeSourceLocalizedNames(entry.localizedNames),
          presentation: normalizeSourcePresentation(entry.presentation),
          chapterOrder: entry.chapterOrder,
          version: entry.manifestVersion,
          language: entry.language,
          type: entry.type,
          nsfw: entry.nsfw,
          homepage: entry.packageHomepage,
          author: entry.packageAuthor,
          description: entry.packageDescription,
          contentRating: entry.packageContentRating,
          minAppVersion: entry.packageMinAppVersion,
          mihonImport: entry.mihonImport,
          comments: entry.comments,
        },
        runtime: {
          abi: 'koma-source-abi-v0.1',
          hostAbi: 'koma-host-v0.1',
          wasmPath: entry.wasmPath ?? '',
          wasmSha256: '',
          wasmSizeBytes: entry.wasmByteCount,
          maxWasmBytes: entry.wasmByteCount,
        },
        permissions: {
          network: false,
          hostImports: [],
          webSessionOrigins: entry.webSessionOrigins ?? [],
          authentication: entry.authentication,
          requiredImageDecodes: entry.requiredImageDecodes,
          requestLimits: entry.requestLimits,
          websitePolicy: entry.websitePolicy,
        },
        operationCapabilities: normalizeSourceOperationCapabilityTokens(entry.capabilities),
        contentPolicy: {
          publicIndex: false,
          marketplace: false,
          builtInSource: false,
          remoteInstall: false,
        },
      },
      wasmBytes: entry.wasmBytes,
      hashOk: entry.hashOk,
      network: false,
      enabled: entry.enabled,
      capabilities: entry.capabilities,
      manifestPath: entry.manifestPath,
      packageManifestUnavailable: entry.packageManifestUnavailable,
      wasmPath: entry.wasmPath,
      archivePath: entry.archivePath,
      packageIconPath: entry.packageIconPath,
      catalogOrigin: entry.catalogOrigin,
      sessionStorageIdentity: entry.sessionStorageIdentity,
      presentationDescription: entry.presentationDescription,
      presentationIcon: entry.presentationIcon,
    })
    if (!registered.ok) {
      // Preserve the existing best-effort reload behavior: one invalid entry
      // must not prevent later installed packages from being restored.
      allRegistered = false
      continue
    }
    changed = true
  }
  if (changed) {
    SourceRuntimeStateBridge.notifyChanged()
  }
  return allRegistered
}

/** A restored raw registry must replace newer in-process imported paths and
 * enabled values. The normal best-effort reload's unchanged shortcut cannot. */
export function restoreInstalledSourcePackagesAfterBackup(context: common.UIAbilityContext): boolean {
  appSourceSettingsStore.invalidateCachedDocument()
  appSourceSettingObservationStore.invalidateCachedDocument()
  const restored = SourceRuntimeRegistry.reloadFromAppLocalMetadata(appSourceMetadataPath(context))
  if (!restored.ok && restored.reasonCode !== 'metadata_missing') return false
  const imported = appSourceRuntimeRegistry.list().filter((entry: SourceRuntimeRegistryEntry): boolean => {
    return entry.importStatus === 'imported'
  })
  imported.forEach((entry: SourceRuntimeRegistryEntry): void => {
    appSourceRuntimeRegistry.remove(entry.sourceId)
  })
  const ok = reloadInstalledSourcePackages(context)
  if (imported.length > 0) SourceRuntimeStateBridge.notifyChanged()
  return ok
}

// Read through the persisted registry without mutating the live app registry.
// Test-only callers use this to verify the same package-icon ownership rules a
// cold app start will use before they exercise the visible source rows.
export function persistedInstalledSourcePackageIconUri(
  context: common.UIAbilityContext,
  id: string,
): string | undefined {
  const reloaded = SourceRuntimeRegistry.reloadFromAppLocalMetadata(appSourceMetadataPath(context))
  if (!reloaded.ok) {
    return undefined
  }
  const entry = reloaded.registry.lookup(id).entry
  return entry === undefined ? undefined : sourceRuntimePackageIconUri(entry)
}

export function bootstrapSourceRuntimeAppRegistry(context: common.Context): number {
  reloadInstalledSourcePackages(context)
  return appSourceRuntimeRegistry.count()
}

@Concurrent
function readInstalledSourcesForStartup(metadataPath: string, snapshot: string): SourceRuntimeRegistryEntry[] | undefined {
  const metadata = JSON.parse(snapshot) as SourceRuntimeRegistryPersistedMetadata
  const reloaded = SourceRuntimeRegistry.reloadFromMetadata(metadataPath, metadata)
  return reloaded.ok ? reloaded.registry.list() : undefined
}

/** Snapshot the recovered registry on its owner. Read and validate installed
 * binaries on a worker while the other startup owners prepare their data. */
export async function bootstrapSourceRuntimeAppRegistryForStartup(context: common.Context): Promise<void> {
  try {
    ensureDirSync(appSourceRoot(context))
    ensureDirSync(appSourcePackagesRoot(context))
    const path = appSourceMetadataPath(context)
    const metadata = SourceRuntimeRegistry.readAppLocalMetadata(path)
    if (metadata === undefined) return
    const started = Date.now()
    const task = new taskpool.Task(readInstalledSourcesForStartup, path, JSON.stringify(metadata))
    const entries = await taskpool.execute(task) as SourceRuntimeRegistryEntry[] | undefined
    if (entries === undefined) return
    publishInstalledSourcePackages(entries)
    DiagnosticLogger.info('source_registry', 'startup_validated', `sources=${entries.length} elapsedMs=${Date.now() - started}`)
  } catch (error) {
    DiagnosticLogger.exception('source_registry', 'startup_worker_failed', error as Error)
    reloadInstalledSourcePackages(context)
  }
}

export function sourceDisplayName(sourceId: string, fallback: string = ''): string {
  const entry = appSourceRuntimeRegistry.lookup(sourceId).entry
  if (entry === undefined) {
    return fallback
  }
  return resolveSourceLocalizedName(entry.manifestName, entry.localizedNames, connectLanguageState().effectiveLocale, entry.presentation)
}

export function sourceDisplayDescription(sourceId: string, fallback: string = ''): string {
  const entry = appSourceRuntimeRegistry.lookup(sourceId).entry
  return entry === undefined ? fallback : resolveSourcePresentationText(
    entry.packageDescription || fallback || entry.presentationDescription, entry.presentation,
    'description', connectLanguageState().effectiveLocale)
}

export function sourceAuthenticationDisplayLabel(sourceId: string, field: string, literal: string): string {
  const entry = appSourceRuntimeRegistry.lookup(sourceId).entry
  return resolveSourcePresentationText(literal, entry?.presentation,
    'authentication.' + field, connectLanguageState().effectiveLocale)
}

export function getInstalledSourcePackage(sourceId: string): InstalledSourcePackage | undefined {
  const entry = appSourceRuntimeRegistry.lookup(sourceId).entry
  return entry === undefined ? undefined : sourcePackageFromEntry(entry)
}

export function listInstalled(): InstalledSourcePackage[] {
  return appSourceRuntimeRegistry.list().map(sourcePackageFromEntry)
}

export async function pickSourcePackageArchive(context: common.UIAbilityContext): Promise<string | undefined> {
  const options = new picker.DocumentSelectOptions()
  options.maxSelectNumber = 1
  options.fileSuffixFilters = [SOURCE_ARCHIVE_SUFFIX_FILTER]
  const documentPicker = new picker.DocumentViewPicker(context)
  const result = await documentPicker.select(options)
  return result.length > 0 ? result[0] : undefined
}

// The serial suffix prevents concurrent imports started in the same millisecond
// from sharing a staging directory; saved paths remain ordinary import paths.
let sourceImportSequence: number = 0
function newSourceImportDirectory(context: common.UIAbilityContext): string {
  return joinSourceRuntimePath(appSourcePackagesRoot(context), `import-${Date.now()}-${++sourceImportSequence}`)
}

function sourceLoginScope(authentication: SourceAuthenticationDescriptor | undefined, webOrigins: string[]): string {
  return JSON.stringify([webOrigins.slice().sort(), authentication?.kind ?? '', authentication?.loginUrl ?? '',
    authentication?.credentialStorage ?? '', authentication?.userAgent ?? '',
    (authentication?.loginUrls ?? []).slice().sort(), (authentication?.sessionCookieNames ?? []).slice().sort(),
    authentication?.webToken ?? null])
}

/** @throws 文件读取、摘要计算或关闭失败时向调用者传播。 */
async function sourceArchiveDigest(path: string): Promise<string> {
  const file = await fs.open(path, fs.OpenMode.READ_ONLY)
  try {
    const hash = cryptoFramework.createMd('SHA256')
    const chunk = new ArrayBuffer(128 * 1024)
    while (true) {
      const count = await fs.read(file.fd, chunk)
      if (count <= 0) break
      await hash.update({ data: new Uint8Array(chunk, 0, count) })
    }
    return buffer.from((await hash.digest()).data).toString('hex')
  } finally {
    await fs.close(file)
  }
}

async function sourceArchiveMatches(path: string, stagedPath: string): Promise<boolean> {
  try {
    if ((await fs.stat(path)).size !== (await fs.stat(stagedPath)).size) return false
    return await sourceArchiveDigest(path) === await sourceArchiveDigest(stagedPath)
  } catch (_error) { return false }
}

/** @throws 安装文件检查失败时向调用者传播。 */
function installedSourceManifestMatches(entry: SourceRuntimeRegistryEntry,
  imported: LocalSourcePackageManifest): boolean {
  if (entry.packageManifestUnavailable === true || entry.manifestPath === undefined || entry.wasmPath === undefined ||
    !fs.accessSync(entry.wasmPath)) return false
  const manifest = readInstalledSourcePackageManifest(entry.manifestPath, entry.wasmPath, entry.wasmBytes,
    entry.sourceId, entry.manifestVersion)
  return manifest !== undefined &&
    JSON.stringify(manifest.permissions.requestLimits) === JSON.stringify(imported.permissions.requestLimits) &&
    JSON.stringify(manifest.permissions.websitePolicy) === JSON.stringify(imported.permissions.websitePolicy) &&
    JSON.stringify(entry.requestLimits) === JSON.stringify(imported.permissions.requestLimits) &&
    JSON.stringify(entry.websitePolicy) === JSON.stringify(imported.permissions.websitePolicy) &&
    JSON.stringify(manifest.package.comments) === JSON.stringify(imported.package.comments) &&
    JSON.stringify(entry.comments) === JSON.stringify(imported.package.comments)
}

/** @throws 源包根目录准备失败时向安装入口传播；进入暂存后的失败沿原流程处理。 */
async function registerSourcePackageArchive(
  context: common.UIAbilityContext,
  archiveBytes: Uint8Array | undefined,
  archiveFileName: string,
  expectedSourceId?: string,
  stagedPackageDir?: string,
  catalogOrigin?: string,
  isCurrent?: () => boolean,
  preserveSessionOnUpdate: boolean = false,
): Promise<SourcePackageInstallResult> {
  ensureDirSync(appSourceRoot(context))
  ensureDirSync(appSourcePackagesRoot(context))
  const packageDir = stagedPackageDir ?? newSourceImportDirectory(context)
  const archivePath = joinSourceRuntimePath(packageDir, archiveFileName)
  const importedRoot = joinSourceRuntimePath(packageDir, 'package')
  let removedExisting: SourceRuntimeRegistryEntry | undefined = undefined
  let removedExistingPosition: number = -1
  let registeredReplacementSourceId: string = ''
  let committed: SourcePackageInstallResult | undefined
  try {
    ensureDirSync(packageDir)
    // The importer writes the same archive before extraction. Writing it here
    // as well duplicated the entire file on the UI thread.
    const imported = await importLocalSourceArchive(archiveBytes, archivePath, importedRoot)
    if (!imported.ok || imported.manifest === undefined || imported.wasmBytes === undefined) {
      await removeAppSourcePackageDir(context, packageDir)
      DiagnosticLogger.error('source_runtime_app_registry', 'import_fail', '[SourceManager] step=import_fail reason=' + (imported.reasonCode ?? 'validation_failed'))
      return { ok: false, reasonCode: imported.reasonCode ?? 'validation_failed' }
    }

    const sourceId = imported.manifest.package.id
    if (expectedSourceId !== undefined && expectedSourceId.length > 0 && sourceId !== expectedSourceId) {
      await removeAppSourcePackageDir(context, packageDir)
      DiagnosticLogger.error('source_runtime_app_registry', 'import_fail', '[SourceManager] step=import_fail reason=source_id_mismatch expected=' + expectedSourceId + ' actual=' + sourceId)
      return { ok: false, reasonCode: 'source_id_mismatch' }
    }
    if (!isSourcePackageMinAppVersionSatisfied(imported.manifest.package.minAppVersion)) {
      await removeAppSourcePackageDir(context, packageDir)
      DiagnosticLogger.error('source_runtime_app_registry', 'import_fail', '[SourceManager] step=import_fail reason=app_version_unsupported')
      return { ok: false, reasonCode: 'app_version_unsupported',
        requiredAppVersion: imported.manifest.package.minAppVersion }
    }
    // An identical archive may repair its installed files without changing
    // publisher or account identity. Only a healthy installation is a no-op.
    const previous = appSourceRuntimeRegistry.lookup(sourceId).entry
    const sameLocalArchive = catalogOrigin === undefined && previous?.archivePath !== undefined &&
      previous.manifestVersion === imported.manifest.package.version && previous.hashOk &&
      await sourceArchiveMatches(previous.archivePath, archivePath) && appSourceRuntimeRegistry.lookup(sourceId).entry === previous
    if (sameLocalArchive && previous !== undefined && installedSourceManifestMatches(previous, imported.manifest)) {
      await removeAppSourcePackageDir(context, packageDir)
      return { ok: true, id: sourceId, name: imported.manifest.package.name }
    }
    // Keep the installed entry available while the worker probes the new bytes.
    // Read its latest position/enabled state only after the asynchronous boundary.
    const detectedCapabilities = await detectSourceRuntimeCapabilities(sourceId, imported.wasmBytes)
    if (isCurrent !== undefined && !isCurrent()) {
      await removeAppSourcePackageDir(context, packageDir)
      return { ok: false, reasonCode: 'subscription_unavailable' }
    }
    removedExistingPosition = appSourceRuntimeRegistry.list().findIndex((entry: SourceRuntimeRegistryEntry): boolean => entry.sourceId === sourceId)
    removedExisting = appSourceRuntimeRegistry.remove(sourceId)
    const replacementEnabled = removedExisting?.enabled ?? true
    const exactLocalRepair = sameLocalArchive && removedExisting === previous
    // A normal update keeps the session only for the same source and login
    // scope. The new package identity still fences previous WASM and HTTP calls.
    // A real package replacement requires a fresh approval for imported web tokens.
    const inheritedSession = removedExisting !== undefined && removedExisting.authentication?.webToken === undefined &&
      imported.manifest.permissions.authentication?.webToken === undefined && (exactLocalRepair ||
      preserveSessionOnUpdate) &&
      sourceLoginScope(removedExisting.authentication, removedExisting.webSessionOrigins ?? []) ===
        sourceLoginScope(imported.manifest.permissions.authentication, imported.manifest.permissions.webSessionOrigins ?? [])
      ? sourceSessionStorageIdentity(removedExisting) : undefined
    const registered = appSourceRuntimeRegistry.register({
      sourceId,
      route: IMPORTED_SOURCE_ROUTE,
      importStatus: 'imported',
      manifest: imported.manifest,
      wasmBytes: imported.wasmBytes,
      hashOk: imported.hashOk === true,
      network: false,
      enabled: replacementEnabled,
      capabilities: detectedCapabilities,
      manifestPath: imported.manifestPath,
      wasmPath: imported.wasmPath,
      archivePath,
      packageIconPath: imported.iconPath,
      presentationDescription: removedExisting?.presentationDescription,
      presentationIcon: removedExisting?.presentationIcon,
      catalogOrigin: exactLocalRepair ? removedExisting?.catalogOrigin :
        (catalogOrigin === undefined ? undefined : removedExisting?.catalogOrigin ?? catalogOrigin),
      sessionStorageIdentity: inheritedSession ?? ('source-session:' + util.generateRandomUUID(true)),
    }, removedExistingPosition)
    if (!registered.ok) {
      restoreRuntimeRegistryEntry(removedExisting, removedExistingPosition)
      await removeAppSourcePackageDir(context, packageDir)
      DiagnosticLogger.error('source_runtime_app_registry', 'import_fail', '[SourceManager] step=import_fail reason=' + (registered.reasonCode ?? 'register_failed'))
      return { ok: false, reasonCode: registered.reasonCode ?? 'register_failed' }
    }
    registeredReplacementSourceId = sourceId
    const persistStartedAt = Date.now()
    persistInstalledSources(context)
    committed = { ok: true, id: sourceId, name: imported.manifest.package.name }
    if (inheritedSession !== undefined && removedExisting !== undefined) {
      SourcePrivateSessionHost.retirePackageCalls(sourceId, sourceWebPackageIdentity(removedExisting))
    }
    if (removedExisting?.authentication?.webToken !== undefined) {
      SourcePrivateSessionHost.retireWebTokenPackage(sourceId, sourceWebPackageIdentity(removedExisting),
        sourceSessionStorageIdentity(removedExisting))
      try { await SourcePrivateSessionHost.disconnectWebToken(sourceId, sourceSessionStorageIdentity(removedExisting)) }
      catch (_error) {
        DiagnosticLogger.warn('source_package', 'web_token_cleanup_failed', 'reason=private_storage_failed')
        committed.refreshFailed = true
      }
    }
    const persistSyncMs = Math.max(0, Date.now() - persistStartedAt)
    const cleanupStartedAt = Date.now()
    if (removedExisting?.archivePath !== undefined) {
      const existingDir = removedExisting.archivePath.replace(/\\/g, '/').replace(/\/[^/]*$/, '')
      try {
        await removeAppSourcePackageDir(context, existingDir)
      } catch (_err) {
      }
    }
    const cleanupAwaitMs = Math.max(0, Date.now() - cleanupStartedAt)
    const publishStartedAt = Date.now()
    appSourceSettingsStore.sourcePackageChanged(sourceId)
    SourceRuntimeStateBridge.notifyChanged()
    DiagnosticLogger.info('source_package', 'import_ok', '[SourceManager] step=import_ok id=' + sourceId +
      ' persistSyncMs=' + persistSyncMs + ' cleanupAwaitMs=' + cleanupAwaitMs +
      ' publishSyncMs=' + Math.max(0, Date.now() - publishStartedAt))
    return committed
  } catch (error) {
    // The registry on disk already points to the replacement. A refresh
    // error cannot roll back the committed entry or delete its files.
    if (committed !== undefined) {
      DiagnosticLogger.exception('source_package', 'install_refresh_failed', error as Error)
      committed.refreshFailed = true
      return committed
    }
    if (registeredReplacementSourceId.length > 0) {
      appSourceRuntimeRegistry.remove(registeredReplacementSourceId)
    }
    restoreRuntimeRegistryEntry(removedExisting, removedExistingPosition)
    try {
      await removeAppSourcePackageDir(context, packageDir)
    } catch (_err) {
    }
    DiagnosticLogger.error('source_runtime_app_registry', 'import_fail', '[SourceManager] step=import_fail reason=import_failed')
    return { ok: false, reasonCode: 'import_failed' }
  }
}

export async function installFromArchive(context: common.UIAbilityContext, uri: string,
  expectedSourceId?: string, isCurrent?: () => boolean): Promise<SourcePackageInstallResult> {
  return BackupRestoreActivity.runWrite(async (): Promise<SourcePackageInstallResult> => {
    DiagnosticLogger.info('source_package', 'import_start', '[SourceManager] step=import_start')
    ensureDirSync(appSourceRoot(context))
    ensureDirSync(appSourcePackagesRoot(context))
    const packageDir = newSourceImportDirectory(context)
    const archiveFileName = sourceArchiveSandboxFileName(uri)
    const archivePath = joinSourceRuntimePath(packageDir, archiveFileName)
    try {
      ensureDirSync(packageDir)
      await copyPickedArchiveUriToSandbox(uri, archivePath)
      return await registerSourcePackageArchive(context, undefined, archiveFileName, expectedSourceId, packageDir,
        undefined, isCurrent)
    } catch (_error) {
      try {
        await removeAppSourcePackageDir(context, packageDir)
      } catch (_err) {
      }
      DiagnosticLogger.error('source_runtime_app_registry', 'import_fail', '[SourceManager] step=import_fail reason=import_failed')
      return { ok: false, reasonCode: 'import_failed' }
    }
  })
}

export async function installFromBytes(
  context: common.UIAbilityContext,
  archiveBytes: Uint8Array,
  pkgFileName: string,
  expectedSourceId?: string,
  catalogOrigin?: string,
  isCurrent?: () => boolean,
  preserveSessionOnUpdate: boolean = false,
): Promise<SourcePackageInstallResult> {
  return BackupRestoreActivity.runWrite(async (): Promise<SourcePackageInstallResult> => {
    DiagnosticLogger.info('source_package', 'import_start', '[SourceManager] step=import_start source=bytes pkg=' + pkgFileName)
    const sanitized = pkgFileName.replace(/[\\/]/g, '_').replace(/^_+|_+$/g, '') || 'source-package.koma'
    const archiveFileName = sanitized.endsWith('.koma') || sanitized.endsWith('.koma-source') ||
      sanitized.endsWith('.koma-source.zip') || sanitized.endsWith('.zip') ? sanitized : sanitized + '.koma'
    return await registerSourcePackageArchive(context, archiveBytes, archiveFileName, expectedSourceId, undefined, catalogOrigin,
      isCurrent, preserveSessionOnUpdate)
  })
}

export function setSourcePresentationMetadata(
  context: common.UIAbilityContext,
  id: string,
  description: string,
  icon: string,
): boolean {
  const existing = appSourceRuntimeRegistry.lookup(id).entry
  if (existing === undefined) {
    return false
  }
  const previousDescription = existing.presentationDescription
  const previousIcon = existing.presentationIcon
  if (!appSourceRuntimeRegistry.setPresentationMetadata(id, description, icon)) {
    return false
  }
  try {
    persistInstalledSources(context)
  } catch (_error) {
    appSourceRuntimeRegistry.setPresentationMetadata(id, previousDescription, previousIcon)
    return false
  }
  SourceRuntimeStateBridge.notifyChanged()
  return true
}

export interface SourceEnabledChangeResult {
  changed: string[]
  failed: string[]
}

export function setSourcesEnabled(context: common.UIAbilityContext, ids: string[],
  enabled: boolean): SourceEnabledChangeResult {
  const changed: SourceRuntimeRegistryEntry[] = []
  const failed: string[] = []
  for (const id of new Set(ids)) {
    const entry = appSourceRuntimeRegistry.lookup(id).entry
    if (entry === undefined) {
      failed.push(id)
    } else if (entry.enabled !== enabled) {
      changed.push(entry)
      entry.enabled = enabled
    }
  }
  if (changed.length === 0) return { changed: [], failed }
  try {
    // Commit once before retiring any session. A failed persistence must leave
    // every source and its live web session in the previous state.
    persistInstalledSources(context)
  } catch (_error) {
    changed.forEach((entry: SourceRuntimeRegistryEntry): void => {
      entry.enabled = !enabled
      failed.push(entry.sourceId)
    })
    return { changed: [], failed }
  }
  changed.forEach((entry: SourceRuntimeRegistryEntry): void => {
    if (!enabled) {
      if (entry.authentication?.webToken !== undefined) {
        SourcePrivateSessionHost.retireWebTokenPackage(entry.sourceId, sourceWebPackageIdentity(entry), sourceSessionStorageIdentity(entry))
      }
      appSourceWebSessionStore.revoke(entry.sourceId)
    }
    DiagnosticLogger.info('source_package', 'step',
      '[SourceManager] step=' + (enabled ? 'enable' : 'disable') + ' id=' + entry.sourceId)
  })
  SourceRuntimeStateBridge.notifyChanged()
  return { changed: changed.map((entry: SourceRuntimeRegistryEntry): string => entry.sourceId), failed }
}

export function setEnabled(context: common.UIAbilityContext, id: string, enabled: boolean): boolean {
  return setSourcesEnabled(context, [id], enabled).failed.length === 0
}

interface SourceRemovePreferenceImage {
  path: string
  exists: boolean
  content: string
}

/** @throws 配置快照读取失败时中止书源移除。 */
function sourceRemovePreferenceImages(context: common.UIAbilityContext): SourceRemovePreferenceImage[] {
  return [SOURCE_SETTINGS_PATH, SOURCE_FILTERS_PATH].map((name: string): SourceRemovePreferenceImage => {
    if (usesSourceConfigurationDatabase(context.filesDir, name)) {
      const saved = readSourceConfigurationSnapshot(context.filesDir, name)
      return { path: name, exists: saved !== undefined, content: saved ?? '' }
    }
    const path = joinSourceRuntimePath(context.filesDir, name)
    const exists = fs.accessSync(path)
    return { path: name, exists, content: exists ? fs.readTextSync(path, { encoding: 'utf-8' }) : '' }
  })
}

/** @throws 配置恢复失败时由书源移除流程报告回滚失败。 */
function restoreSourceRemovePreferences(filesDir: string, images: SourceRemovePreferenceImage[]): void {
  try {
    images.forEach((image: SourceRemovePreferenceImage) => {
      if (usesSourceConfigurationDatabase(filesDir, image.path)) {
        restoreSourceConfigurationSnapshot(filesDir, image.path, image.exists ? image.content : undefined)
        return
      }
      const path = joinSourceRuntimePath(filesDir, image.path)
      if (image.exists) {
        if (!fs.accessSync(path) || fs.readTextSync(path, { encoding: 'utf-8' }) !== image.content) {
          writeAppTextFile(path, image.content)
        }
      } else if (fs.accessSync(path)) {
        fs.unlinkSync(path)
      }
    })
  } finally { appSourceSettingsStore.invalidateCachedDocument() }
}

export async function remove(context: common.UIAbilityContext, id: string, beforeRemove?: () => void): Promise<boolean> {
  return BackupRestoreActivity.runWrite(() => appSourceSettingObservationStore.withSourceRemoved(id, async (): Promise<boolean> => {
    const entry = appSourceRuntimeRegistry.lookup(id).entry
    if (entry === undefined) return false
    // The host's library may retain public identity before it becomes unavailable.
    // Failure stops removal; this hook never transfers source settings or sessions.
    beforeRemove?.()
    await SourcePrivateSessionHost.withScopeRemoved(entry.sourceId, sourceWebPackageIdentity(entry), async (): Promise<void> => {
      // The Asset fence may await a running commit. Snapshot public files only
      // now so another source's intervening settings are never rolled back.
      if (appSourceRuntimeRegistry.lookup(id).entry !== entry) throw new Error('source_remove_source_changed')
      appSourceSettingsStore.exportAll()
      appSourceFilterPreferencesStore.exportAll()
      const images = sourceRemovePreferenceImages(context)
      try {
        // No awaited work or runtime/package removal before all file commits.
        appSourceSettingsStore.removeSource(entry.sourceId)
        appSourceFilterPreferencesStore.removeSource(entry.sourceId)
        persistInstalledSources(context, entry.sourceId)
      } catch (_error) {
        try {
          restoreSourceRemovePreferences(context.filesDir, images)
        } catch (_restoreError) {
          throw new Error('source_remove_rollback_failed')
        }
        throw new Error('source_remove_commit_failed')
      }
      appSourceRuntimeRegistry.remove(entry.sourceId)
    }, entry.sessionStorageIdentity, entry.authentication?.webToken !== undefined)
    appSourceWebSessionStore.revoke(entry.sourceId)
    clearSourceRuntimeDiagnostic(entry.sourceId)
    SourceRuntimeStateBridge.notifyChanged()
    DiagnosticLogger.info('source_package', 'remove', '[SourceManager] step=remove id=' + entry.sourceId)
    if (entry.archivePath !== undefined) {
      const packageDir = entry.archivePath.replace(/\\/g, '/').replace(/\/[^/]*$/, '')
      try {
        await removeAppSourcePackageDir(context, packageDir)
      } catch (_err) {
        // Unreferenced package cleanup is after the committed removal.
      }
    }
    return true
  }))
}

export function runSmoke(id: string): SourcePackageSmokeResult {
  const sourceInfoResult = runRegisteredSourceRequestById(
    appSourceRuntimeRegistry,
    id,
    sourceManagerSmokeSourceInfoRequest(id),
  )
  if (sourceInfoResult.ok) {
    DiagnosticLogger.info('source_package', 'smoke_ok', '[SourceManager] step=smoke_ok id=' + id + ' operation=source_info')
    const passed: SourcePackageSmokeResult = { ok: true, id, firstTitle: 'source_info' }
    setSourceRuntimeDiagnostic(passed)
    return passed
  }
  if (!sourceInfoResult.attemptedWamrExecution) {
    const failed: SourcePackageSmokeResult = { ok: false, id, reasonCode: sourceInfoResult.reasonCode ?? 'smoke_failed' }
    setSourceRuntimeDiagnostic(failed)
    return failed
  }

  const fixtureResult = runRegisteredSourceRequestById(
    appSourceRuntimeRegistry,
    id,
    sourceManagerSmokeFixtureSearchRequest(id),
  )
  if (!fixtureResult.ok) {
    const failed: SourcePackageSmokeResult = { ok: false, id, reasonCode: sourceInfoResult.reasonCode ?? fixtureResult.reasonCode ?? 'smoke_failed' }
    setSourceRuntimeDiagnostic(failed)
    return failed
  }
  DiagnosticLogger.info('source_package', 'smoke_ok', '[SourceManager] step=smoke_ok id=' + id + ' operation=search')
  const passed: SourcePackageSmokeResult = { ok: true, id, firstTitle: 'Fixture Series' }
  setSourceRuntimeDiagnostic(passed)
  return passed
}

export async function runSmokeAsync(id: string): Promise<SourcePackageSmokeResult> {
  const sourceInfoResult = await runRegisteredSourceRequestByIdAsync(
    appSourceRuntimeRegistry,
    id,
    sourceManagerSmokeSourceInfoRequest(id),
  )
  if (sourceInfoResult.ok) {
    DiagnosticLogger.info('source_package', 'smoke_ok', '[SourceManager] step=smoke_ok id=' + id + ' operation=source_info')
    const passed: SourcePackageSmokeResult = { ok: true, id, firstTitle: 'source_info' }
    setSourceRuntimeDiagnostic(passed)
    return passed
  }
  if (!sourceInfoResult.attemptedWamrExecution) {
    const failed: SourcePackageSmokeResult = { ok: false, id, reasonCode: sourceInfoResult.reasonCode ?? 'smoke_failed' }
    setSourceRuntimeDiagnostic(failed)
    return failed
  }

  const fixtureResult = await runRegisteredSourceRequestByIdAsync(
    appSourceRuntimeRegistry,
    id,
    sourceManagerSmokeFixtureSearchRequest(id),
  )
  if (!fixtureResult.ok) {
    const failed: SourcePackageSmokeResult = { ok: false, id, reasonCode: sourceInfoResult.reasonCode ?? fixtureResult.reasonCode ?? 'smoke_failed' }
    setSourceRuntimeDiagnostic(failed)
    return failed
  }
  DiagnosticLogger.info('source_package', 'smoke_ok', '[SourceManager] step=smoke_ok id=' + id + ' operation=search')
  const passed: SourcePackageSmokeResult = { ok: true, id, firstTitle: 'Fixture Series' }
  setSourceRuntimeDiagnostic(passed)
  return passed
}

/** Read the admitted package declaration; never guess chronology from IDs or titles. */
export function sourceChapterOrderFor(sourceId: string | undefined): SourceChapterOrder | undefined {
  return sourceId === undefined ? undefined : appSourceRuntimeRegistry.lookup(sourceId).entry?.chapterOrder
}
