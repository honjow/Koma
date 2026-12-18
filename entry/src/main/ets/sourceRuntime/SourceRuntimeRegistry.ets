import { validHostFeatureDeclarations } from './SourcePackageMetadata'
import { SourcePresentation, normalizeSourcePresentation } from './SourcePresentation'
import { SourceCommentsCapability, normalizeSourceCommentsCapability } from './SourceCommentsContract'
import { SourceWebsitePolicy } from './SourceWebsitePolicy'
import { SourceRateLimitRule } from './SourceRequestPolicy'
import { sourceRequiredImageDecodes, validSourceRequiredImageDecodes } from './SourceRequiredImageDecodeDeclaration'
import { SourceAuthenticationDescriptor, sourceAuthenticationDescriptor, validSourceAuthentication } from './SourceAuthenticationDescriptor'
import { SourceChapterOrder, isValidSourceChapterOrder } from './SourceChapterOrder'
import { NativeSourceRuntime } from './NativeSourceRuntime'
import { writeAppTextFile } from '../model/AppFileTextPersistence'
import { readSourceRegistryMetadata, usesSourceRegistryDatabase, writeSourceRegistryMetadata } from './SourceRegistryDatabase'
import { fileIo as fs, fileUri } from '@kit.CoreFileKit'
import {
  LocalSourcePackageManifest,
  isValidSourcePackageMinAppVersion,
  validSourceWebSessionOrigins,
  normalizeSourceHomepage,
  normalizeSourceOperationCapabilityToken,
  normalizeSourceOperationCapabilityTokens,
  isSourcePackageIconFileName,
  readInstalledSourcePackageManifest,
  SOURCE_PACKAGE_MANIFEST_FILE,
  SOURCE_PACKAGE_WASM_FILE,
  SOURCE_REPO_PACKAGE_MANIFEST_FILE,
  SOURCE_REPO_PACKAGE_WASM_FILE,
} from './SourcePackageImporter'

import { isInvalidSourceLocalizedNames, normalizeSourceLocalizedNames } from './SourceLocalizedNames'
import { MihonSourceIdentity } from './MihonSourceIdentity'

export type SourceRuntimeRegistryRouteStatus = 'staged' | 'imported'

export interface SourceRuntimeRegistryEntryInput {
  sourceId: string
  route: string
  importStatus: SourceRuntimeRegistryRouteStatus
  manifest: LocalSourcePackageManifest
  wasmBytes: Uint8Array
  hashOk: boolean
  network: boolean
  enabled?: boolean
  capabilities?: string[]
  manifestPath?: string
  packageManifestUnavailable?: boolean
  wasmPath?: string
  archivePath?: string
  packageIconPath?: string
  catalogOrigin?: string
  sessionStorageIdentity?: string
  packageHomepage?: string
  packageAuthor?: string
  packageDescription?: string
  packageContentRating?: string
  packageMinAppVersion?: string
  requiredHostFeatures?: string[]
  optionalHostFeatures?: string[]
  webSessionOrigins?: string[]
  authentication?: SourceAuthenticationDescriptor
  requiredImageDecodes?: string[]
  requestLimits?: SourceRateLimitRule[]
  websitePolicy?: SourceWebsitePolicy
  presentationDescription?: string
  presentationIcon?: string
}

export interface SourceRuntimeRegistryEntry {
  mihonImport?: MihonSourceIdentity
  comments?: SourceCommentsCapability
  chapterOrder?: SourceChapterOrder
  sourceId: string
  manifestId: string
  manifestName: string
  localizedNames?: Record<string, string>
  presentation?: SourcePresentation
  manifestVersion: string
  route: string
  importStatus: SourceRuntimeRegistryRouteStatus
  wasmBytes: Uint8Array
  wasmByteCount: number
  hashOk: boolean
  network: boolean
  enabled: boolean
  language: string
  type: string
  nsfw: boolean
  capabilities: string[]
  validationEvidence: string[]
  manifestPath?: string
  packageManifestUnavailable?: boolean
  wasmPath?: string
  archivePath?: string
  packageIconPath?: string
  catalogOrigin?: string
  sessionStorageIdentity?: string
  packageHomepage?: string
  packageAuthor: string
  packageDescription: string
  packageContentRating: string
  packageMinAppVersion: string
  requiredHostFeatures?: string[]
  optionalHostFeatures?: string[]
  webSessionOrigins?: string[]
  authentication?: SourceAuthenticationDescriptor
  requiredImageDecodes?: string[]
  requestLimits?: SourceRateLimitRule[]
  websitePolicy?: SourceWebsitePolicy
  presentationDescription: string
  presentationIcon: string
}

export interface SourceRuntimeRegistryRegisterResult {
  ok: boolean
  reasonCode?: string
  entry?: SourceRuntimeRegistryEntry
  sourceCount: number
}

export interface SourceRuntimeRegistryLookupResult {
  ok: boolean
  reasonCode?: string
  entry?: SourceRuntimeRegistryEntry
  sourceCount: number
}

export interface SourceRuntimeRegistryPersistedEntry {
  chapterOrder?: SourceChapterOrder
  sourceId: string
  manifestId: string
  manifestName: string
  localizedNames?: Record<string, string>
  presentation?: SourcePresentation
  manifestVersion: string
  route: string
  importStatus: SourceRuntimeRegistryRouteStatus
  wasmByteCount: number
  hashOk: boolean
  network: boolean
  enabled?: boolean
  language?: string
  type?: string
  nsfw?: boolean
  capabilities?: string[]
  wasmPath?: string
  manifestPath?: string
  archivePath?: string
  packageIconPath?: string
  catalogOrigin?: string
  sessionStorageIdentity?: string
  packageHomepage?: string
  packageAuthor?: string
  packageDescription?: string
  packageContentRating?: string
  packageMinAppVersion?: string
  requiredHostFeatures?: string[]
  optionalHostFeatures?: string[]
  webSessionOrigins?: string[]
  authentication?: SourceAuthenticationDescriptor
  requiredImageDecodes?: string[]
  presentationDescription?: string
  presentationIcon?: string
}

export interface SourceRuntimeRegistryPersistedMetadata {
  schemaVersion: number
  entries: SourceRuntimeRegistryPersistedEntry[]
}

export interface SourceRuntimeRegistryPersistResult {
  ok: boolean
  reasonCode?: string
  metadataPath: string
  persistedSourceCount: number
}

export interface SourceRuntimeRegistryReloadResult {
  ok: boolean
  reasonCode?: string
  metadataPath: string
  registry: SourceRuntimeRegistry
  reloadedSourceCount: number
}

// Only the names and filter fields of the already validated installation.
// Callers must treat its localized resources as read-only. Use a complete
// installed summary for visible rows, navigation and source operations.
export interface SourceRuntimeCatalogItem {
  sourceId: string
  displayName: string
  localizedNames?: Record<string, string>
  presentation?: SourcePresentation
  version: string
  enabled: boolean
  language: string
  nsfw: boolean
  contentRating?: string
}

export interface SourceRuntimeSearchSource extends SourceRuntimeCatalogItem {
  webSessionOrigins?: string[]
  authentication?: SourceAuthenticationDescriptor
  capabilities: string[]
}

export interface SourceRuntimeRegistryInstalledSourceSummary extends SourceRuntimeSearchSource {
  wasmByteCount: number
  importStatus: SourceRuntimeRegistryRouteStatus
  networkEnabled: boolean
  httpEnabled: boolean
  requiredImageDecodes?: string[]
  requestLimits?: SourceRateLimitRule[]
  websitePolicy?: SourceWebsitePolicy
  status: string
  homepage?: string
  description?: string
  icon?: string
}

export function sourceRuntimeEntryEnabled(entry: SourceRuntimeRegistryEntry | undefined): boolean {
  return entry !== undefined && entry.enabled !== false && entry.packageManifestUnavailable !== true
}

function normalizeSourceRuntimeSourceId(sourceId: string): string {
  return sourceId.trim()
}

function normalizePresentationText(value: string | undefined): string {
  return typeof value === 'string' ? value.trim() : ''
}

function normalizedSourceRuntimePath(value: string | undefined): string {
  return typeof value === 'string'
    ? value.trim().replace(/\\/g, '/').replace(/\/+$/, '')
    : ''
}

// `packageIconPath` is persisted metadata. Never turn an arbitrary persisted
// path into a sandbox URI: an installed package icon must be the one fixed
// asset beside that entry's archived package.
/** @throws 文件访问检查异常交给备份流程处理，展示时则沿用无图标回退 */
export function sourceRuntimePackageIconPath(entry: SourceRuntimeRegistryEntry): string | undefined {
  const archivePath = normalizedSourceRuntimePath(entry.archivePath)
  const wasmPath = normalizedSourceRuntimePath(entry.wasmPath)
  const iconPath = normalizedSourceRuntimePath(entry.packageIconPath)
  if (archivePath.length === 0 || wasmPath.length === 0 || iconPath.length === 0) {
    return undefined
  }
  const packageDir = archivePath.replace(/\/[^/]*$/, '')
  const expectedWasmPath = `${packageDir}/package/${SOURCE_REPO_PACKAGE_WASM_FILE}`
  const iconName = iconPath.substring(iconPath.lastIndexOf('/') + 1)
  if (!isSourcePackageIconFileName(iconName)) return undefined
  const expectedIconPath = `${packageDir}/package/${iconName}`
  if (wasmPath !== expectedWasmPath || iconPath !== expectedIconPath || !fs.accessSync(iconPath)) {
    return undefined
  }
  return iconPath
}

export function sourceRuntimePackageIconUri(entry: SourceRuntimeRegistryEntry): string | undefined {
  try {
    const iconPath = sourceRuntimePackageIconPath(entry)
    return iconPath === undefined ? undefined : fileUri.getUriFromPath(iconPath)
  } catch (_err) {
    return undefined
  }
}

function sourceRuntimeRegistryEvidence(input: SourceRuntimeRegistryEntryInput): string[] {
  const evidence: string[] = []
  if (input.hashOk) {
    evidence.push('hashOk:true')
  }
  if (input.network === false) {
    evidence.push('network:false')
  }
  evidence.push(`wasmBytes:${input.wasmBytes.byteLength}`)
  evidence.push(`manifestId:${input.manifest.package.id}`)
  evidence.push(`manifestVersion:${input.manifest.package.version}`)
  evidence.push(`route:${input.route}`)
  evidence.push(`importStatus:${input.importStatus}`)
  evidence.push(`enabled:${input.enabled === false ? 'false' : 'true'}`)
  return evidence
}

function capabilitiesFromManifest(manifest: LocalSourcePackageManifest): string[] {
  const capabilities: string[] = ['search', 'detail', 'chapters', 'pages']
  const operationCapabilities = normalizeSourceOperationCapabilityTokens(manifest.operationCapabilities)
  operationCapabilities.forEach((capability: string) => {
    if (capabilities.indexOf(capability) < 0) {
      capabilities.push(capability)
    }
  })
  if (manifest.permissions.network) {
    capabilities.push('network')
  }
  if (manifest.permissions.hostImports.length > 0) {
    capabilities.push('hostImports:' + manifest.permissions.hostImports.length.toString())
  }
  return capabilities
}

function displayCapabilityTokenAllowed(token: string): boolean {
  return normalizeSourceOperationCapabilityToken(token) === token ||
    token === 'network' ||
    token.startsWith('hostImports:')
}

function normalizedCapabilityList(input: string[] | undefined, manifest: LocalSourcePackageManifest): string[] {
  const manifestCapabilities = capabilitiesFromManifest(manifest)
  if (input === undefined || input.length === 0) {
    return manifestCapabilities
  }
  const capabilities: string[] = []
  input.forEach((item: string) => {
    const trimmed = item.trim()
    const isOperationCapability = normalizeSourceOperationCapabilityToken(trimmed) === trimmed
    if (displayCapabilityTokenAllowed(trimmed) &&
      (isOperationCapability || manifestCapabilities.indexOf(trimmed) >= 0) &&
      capabilities.indexOf(trimmed) < 0) {
      capabilities.push(trimmed)
    }
  })
  return capabilities.length > 0 ? capabilities : manifestCapabilities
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

function writeTextSync(path: string, payload: string): void {
  writeAppTextFile(path, payload)
}

/** @throws 注册文件读取失败时向调用者传播。 */
function readTextSync(path: string): string {
  return fs.readTextSync(path, { encoding: 'utf-8' })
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

// Metadata commits need a readable, regular file of the admitted size, not
// another copy of every installed WASM. Import and cold reload still read bytes.
/** @throws 文件不可读或不是普通文件时向调用者传播。 */
function readableFileSizeSync(path: string): number {
  let file: fs.File | undefined = undefined
  try {
    file = fs.openSync(path, fs.OpenMode.READ_ONLY)
    const stat = fs.statSync(file.fd)
    if (!stat.isFile()) throw new Error('Source WASM must be a regular file')
    return stat.size
  } finally {
    closeFileQuietly(file)
  }
}

/** @throws 注册目录检查或创建失败时向调用者传播。 */
function ensureDirSync(path: string): void {
  if (fs.accessSync(path)) {
    return
  }
  fs.mkdirSync(path, true)
}

function parentPath(path: string): string {
  const normalized = path.replace(/\\/g, '/')
  const marker = normalized.lastIndexOf('/')
  return marker < 0 ? '' : normalized.substring(0, marker)
}

/** @throws 注册表目录创建失败时向持久化流程传播。 */
function ensureParentDirSync(path: string): void {
  const parent = parentPath(path)
  if (parent.length > 0) {
    ensureDirSync(parent)
  }
}

/** @throws 安装清单路径检查失败时向调用者传播。 */
function installedManifestPath(entry: SourceRuntimeRegistryPersistedEntry, wasmPath: string): string | undefined {
  if (entry.manifestPath !== undefined) return entry.manifestPath
  const packageDir = parentPath(entry.archivePath ?? '') + '/package/'
  if (wasmPath !== packageDir + SOURCE_REPO_PACKAGE_WASM_FILE &&
    wasmPath !== packageDir + SOURCE_PACKAGE_WASM_FILE) return undefined
  const sourceRepoManifest = packageDir + SOURCE_REPO_PACKAGE_MANIFEST_FILE
  return fs.accessSync(sourceRepoManifest) ? sourceRepoManifest : packageDir + SOURCE_PACKAGE_MANIFEST_FILE
}

function manifestForReload(entry: SourceRuntimeRegistryPersistedEntry,
  installedManifest?: LocalSourcePackageManifest): LocalSourcePackageManifest {
  return {
    schemaVersion: 1,
    package: {
      id: entry.manifestId,
      name: entry.manifestName,
      localizedNames: normalizeSourceLocalizedNames(entry.localizedNames),
      presentation: normalizeSourcePresentation(installedManifest === undefined ? entry.presentation : installedManifest.package.presentation),
      chapterOrder: entry.chapterOrder,
      version: entry.manifestVersion,
      language: entry.language ?? 'en',
      type: entry.type ?? 'wasm-source-fixture',
      nsfw: entry.nsfw === true,
      homepage: normalizeSourceHomepage(entry.packageHomepage),
      author: entry.packageAuthor ?? '',
      description: entry.packageDescription ?? '',
      contentRating: entry.packageContentRating ?? '',
      minAppVersion: installedManifest?.package.minAppVersion ?? entry.packageMinAppVersion ?? '',
      requiredHostFeatures: installedManifest?.package.requiredHostFeatures ?? entry.requiredHostFeatures,
      optionalHostFeatures: installedManifest?.package.optionalHostFeatures ?? entry.optionalHostFeatures,
      mihonImport: installedManifest?.package.mihonImport,
      comments: normalizeSourceCommentsCapability(installedManifest?.package.comments),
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
      authentication: sourceAuthenticationDescriptor(entry.authentication),
      requiredImageDecodes: sourceRequiredImageDecodes(entry.requiredImageDecodes),
      // The installed package owns these rules. Ignore copies written by old
      // registries even if present, so an App upgrade cannot retain stale rules.
      requestLimits: installedManifest?.permissions.requestLimits,
      websitePolicy: installedManifest?.permissions.websitePolicy,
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

function persistedEntryFromRegistryEntry(entry: SourceRuntimeRegistryEntry): SourceRuntimeRegistryPersistedEntry {
  return {
    sourceId: entry.sourceId,
    manifestId: entry.manifestId,
    manifestName: entry.manifestName,
    localizedNames: normalizeSourceLocalizedNames(entry.localizedNames),
    presentation: normalizeSourcePresentation(entry.presentation),
    chapterOrder: entry.chapterOrder,
    manifestVersion: entry.manifestVersion,
    route: entry.route,
    importStatus: entry.importStatus,
    wasmByteCount: entry.wasmByteCount,
    hashOk: entry.hashOk,
    network: entry.network,
    enabled: entry.enabled,
    language: entry.language,
    type: entry.type,
    nsfw: entry.nsfw,
    capabilities: entry.capabilities,
    wasmPath: entry.wasmPath,
    manifestPath: entry.manifestPath,
    archivePath: entry.archivePath,
    packageIconPath: entry.packageIconPath,
    catalogOrigin: entry.catalogOrigin,
    sessionStorageIdentity: entry.sessionStorageIdentity,
    packageHomepage: normalizeSourceHomepage(entry.packageHomepage),
    packageAuthor: entry.packageAuthor,
    packageDescription: entry.packageDescription,
    packageContentRating: entry.packageContentRating,
    packageMinAppVersion: entry.packageMinAppVersion,
    requiredHostFeatures: entry.requiredHostFeatures,
    optionalHostFeatures: entry.optionalHostFeatures,
    webSessionOrigins: entry.webSessionOrigins ?? [],
    authentication: sourceAuthenticationDescriptor(entry.authentication),
    requiredImageDecodes: sourceRequiredImageDecodes(entry.requiredImageDecodes),
    presentationDescription: entry.presentationDescription,
    presentationIcon: entry.presentationIcon,
  }
}

function reloadFailure(
  reasonCode: string,
  metadataPath: string,
  registry: SourceRuntimeRegistry,
): SourceRuntimeRegistryReloadResult {
  return {
    ok: false,
    reasonCode,
    metadataPath,
    registry,
    reloadedSourceCount: registry.count(),
  }
}

function isPositiveInteger(value: number): boolean {
  return Number.isInteger(value) && value > 0
}

function optionalPersistedPathIsValid(value: string | undefined): boolean {
  return value === undefined || typeof value === 'string'
}

function persistedEntryShapeInvalid(entry: SourceRuntimeRegistryPersistedEntry): boolean {
  if (typeof entry.sourceId !== 'string' ||
    typeof entry.manifestId !== 'string' ||
    typeof entry.manifestName !== 'string' ||
    typeof entry.manifestVersion !== 'string' ||
    typeof entry.route !== 'string' ||
    typeof entry.importStatus !== 'string' ||
    typeof entry.wasmPath !== 'string') {
    return true
  }
  if (!isValidSourceChapterOrder(entry.chapterOrder) || isInvalidSourceLocalizedNames(entry.localizedNames)) {
    return true
  }
  if (entry.importStatus !== 'staged' && entry.importStatus !== 'imported') {
    return true
  }
  if (typeof entry.wasmByteCount !== 'number' || !isPositiveInteger(entry.wasmByteCount)) {
    return true
  }
  if (entry.hashOk !== true || entry.network !== false) {
    return true
  }
  if (entry.enabled !== undefined && typeof entry.enabled !== 'boolean') {
    return true
  }
  if (entry.language !== undefined && typeof entry.language !== 'string') {
    return true
  }
  if (entry.type !== undefined && typeof entry.type !== 'string') {
    return true
  }
  if (entry.nsfw !== undefined && typeof entry.nsfw !== 'boolean') {
    return true
  }
  if (entry.capabilities !== undefined) {
    if (!Array.isArray(entry.capabilities)) {
      return true
    }
    for (let index = 0; index < entry.capabilities.length; index += 1) {
      if (typeof entry.capabilities[index] !== 'string') {
        return true
      }
    }
  }
  if (entry.catalogOrigin !== undefined && typeof entry.catalogOrigin !== 'string') return true
  if (entry.sessionStorageIdentity !== undefined &&
    (typeof entry.sessionStorageIdentity !== 'string' || entry.sessionStorageIdentity.length === 0)) return true
  if (entry.presentationDescription !== undefined && typeof entry.presentationDescription !== 'string') {
    return true
  }
  if (entry.packageAuthor !== undefined && typeof entry.packageAuthor !== 'string') {
    return true
  }
  if (entry.packageDescription !== undefined && typeof entry.packageDescription !== 'string') {
    return true
  }
  if (entry.packageContentRating !== undefined && typeof entry.packageContentRating !== 'string') {
    return true
  }
  if (!validSourceWebSessionOrigins(entry.webSessionOrigins) ||
    !validSourceAuthentication(entry.authentication, entry.webSessionOrigins) ||
    !validSourceRequiredImageDecodes(entry.requiredImageDecodes)) return true
  if (entry.packageMinAppVersion !== undefined && typeof entry.packageMinAppVersion !== 'string') {
    return true
  }
  if (!validHostFeatureDeclarations(entry.requiredHostFeatures, entry.optionalHostFeatures) || !isValidSourcePackageMinAppVersion(entry.packageMinAppVersion)) {
    return true
  }
  if (entry.presentationIcon !== undefined && typeof entry.presentationIcon !== 'string') {
    return true
  }
  return !optionalPersistedPathIsValid(entry.manifestPath) ||
    !optionalPersistedPathIsValid(entry.archivePath) ||
    !optionalPersistedPathIsValid(entry.packageIconPath)
}

export class SourceRuntimeRegistry {
  private entries: SourceRuntimeRegistryEntry[] = []
  // Preserve installation order separately. Cover, detail and reader lookups
  // must not walk the entire installed list for each source ID.
  private byId: Map<string, SourceRuntimeRegistryEntry> = new Map<string, SourceRuntimeRegistryEntry>()

  /** Only the result of reloadFromMetadata may enter here, after the app version
   * check. The worker has already called register for every package. A nonempty
   * owner or an inconsistent transfer must use the existing merge path. */
  initializeFromValidatedReload(entries: SourceRuntimeRegistryEntry[]): boolean {
    if (this.entries.length > 0) return false
    const index = new Map<string, SourceRuntimeRegistryEntry>()
    for (const entry of entries) {
      if (!entry.hashOk || entry.network !== false || entry.wasmByteCount <= 0 ||
        entry.wasmBytes.byteLength !== entry.wasmByteCount || entry.sourceId.length === 0 ||
        index.has(entry.sourceId)) return false
      index.set(entry.sourceId, entry)
    }
    this.entries = entries.slice()
    this.byId = index
    return true
  }

  register(input: SourceRuntimeRegistryEntryInput, insertionIndex?: number): SourceRuntimeRegistryRegisterResult {
    const sourceId = normalizeSourceRuntimeSourceId(input.sourceId)
    if (sourceId.length === 0) {
      return { ok: false, reasonCode: 'missing_source_id', sourceCount: this.entries.length }
    }
    if (input.manifest.package.id.trim().length === 0) {
      return { ok: false, reasonCode: 'missing_manifest_id', sourceCount: this.entries.length }
    }
    if (!input.hashOk || input.network !== false || input.wasmBytes.byteLength <= 0) {
      return { ok: false, reasonCode: 'validation_failed', sourceCount: this.entries.length }
    }
    if (!isValidSourceChapterOrder(input.manifest.package.chapterOrder) ||
      isInvalidSourceLocalizedNames(input.manifest.package.localizedNames) ||
      !validHostFeatureDeclarations(input.manifest.package.requiredHostFeatures, input.manifest.package.optionalHostFeatures) ||
      !isValidSourcePackageMinAppVersion(input.manifest.package.minAppVersion)) {
      return { ok: false, reasonCode: 'validation_failed', sourceCount: this.entries.length }
    }
    if (this.byId.has(sourceId)) {
      return { ok: false, reasonCode: 'duplicate_source_id', sourceCount: this.entries.length }
    }

    const entry: SourceRuntimeRegistryEntry = {
      sourceId,
      manifestId: input.manifest.package.id,
      manifestName: input.manifest.package.name,
      localizedNames: normalizeSourceLocalizedNames(input.manifest.package.localizedNames),
      presentation: normalizeSourcePresentation(input.manifest.package.presentation),
      chapterOrder: input.manifest.package.chapterOrder,
      manifestVersion: input.manifest.package.version,
      route: input.route,
      importStatus: input.importStatus,
      wasmBytes: input.wasmBytes,
      wasmByteCount: input.wasmBytes.byteLength,
      hashOk: input.hashOk,
      network: input.network,
      enabled: input.enabled === false ? false : true,
      language: input.manifest.package.language,
      type: input.manifest.package.type,
      nsfw: input.manifest.package.nsfw,
      capabilities: normalizedCapabilityList(input.capabilities, input.manifest),
      validationEvidence: sourceRuntimeRegistryEvidence(input),
      manifestPath: input.manifestPath,
      packageManifestUnavailable: input.packageManifestUnavailable,
      wasmPath: input.wasmPath,
      archivePath: input.archivePath,
      packageIconPath: input.packageIconPath,
      catalogOrigin: input.catalogOrigin,
      sessionStorageIdentity: input.sessionStorageIdentity,
      packageHomepage: normalizeSourceHomepage(input.manifest.package.homepage),
      packageAuthor: normalizePresentationText(input.manifest.package.author),
      packageDescription: normalizePresentationText(input.manifest.package.description),
      packageContentRating: normalizePresentationText(input.manifest.package.contentRating),
      packageMinAppVersion: normalizePresentationText(input.manifest.package.minAppVersion),
      requiredHostFeatures: input.manifest.package.requiredHostFeatures,
      optionalHostFeatures: input.manifest.package.optionalHostFeatures,
      mihonImport: input.manifest.package.mihonImport,
      comments: normalizeSourceCommentsCapability(input.manifest.package.comments),
      webSessionOrigins: input.manifest.permissions.webSessionOrigins ?? [],
      authentication: sourceAuthenticationDescriptor(input.manifest.permissions.authentication),
      requiredImageDecodes: sourceRequiredImageDecodes(input.manifest.permissions.requiredImageDecodes),
      requestLimits: input.manifest.permissions.requestLimits,
      websitePolicy: input.manifest.permissions.websitePolicy,
      presentationDescription: normalizePresentationText(input.presentationDescription),
      presentationIcon: normalizePresentationText(input.presentationIcon),
    }
    // Replacing a package must preserve its position in installed-source lists.
    const position = insertionIndex === undefined || insertionIndex < 0
      ? this.entries.length : Math.min(insertionIndex, this.entries.length)
    this.entries.splice(position, 0, entry)
    this.byId.set(sourceId, entry)
    return { ok: true, entry, sourceCount: this.entries.length }
  }

  lookup(sourceId: string): SourceRuntimeRegistryLookupResult {
    const normalized = normalizeSourceRuntimeSourceId(sourceId)
    if (normalized.length === 0) {
      return { ok: false, reasonCode: 'missing_source_id', sourceCount: this.entries.length }
    }
    const entry = this.byId.get(normalized)
    if (entry !== undefined) return { ok: true, entry, sourceCount: this.entries.length }
    return { ok: false, reasonCode: 'source_id_not_registered', sourceCount: this.entries.length }
  }

  count(): number {
    return this.entries.length
  }

  list(): SourceRuntimeRegistryEntry[] {
    return this.entries.slice()
  }

  setEnabled(sourceId: string, enabled: boolean): boolean {
    const entry = this.byId.get(normalizeSourceRuntimeSourceId(sourceId))
    if (entry === undefined) return false
    entry.enabled = enabled
    return true
  }

  setPresentationMetadata(sourceId: string, description: string, icon: string): boolean {
    const entry = this.byId.get(normalizeSourceRuntimeSourceId(sourceId))
    if (entry === undefined) return false
    entry.presentationDescription = normalizePresentationText(description)
    entry.presentationIcon = normalizePresentationText(icon)
    return true
  }

  remove(sourceId: string): SourceRuntimeRegistryEntry | undefined {
    const normalized = normalizeSourceRuntimeSourceId(sourceId)
    for (let index = 0; index < this.entries.length; index += 1) {
      if (this.entries[index].sourceId === normalized) {
        const removed = this.entries[index]
        this.entries.splice(index, 1)
        this.byId.delete(normalized)
        return removed
      }
    }
    return undefined
  }

  listInstalledSourceCatalog(): SourceRuntimeCatalogItem[] {
    const items: SourceRuntimeCatalogItem[] = []
    for (const entry of this.entries) {
      if (!entry.enabled) continue
      // Registration and the startup worker already normalized both sets of
      // names. There is no need to walk each translated description, build
      // credentials or touch a package file just to group and order sources.
      items.push({
        sourceId: entry.sourceId,
        displayName: entry.manifestName,
        localizedNames: entry.localizedNames,
        presentation: entry.presentation,
        version: entry.manifestVersion,
        enabled: entry.enabled,
        language: entry.language,
        nsfw: entry.nsfw,
        contentRating: entry.packageContentRating,
      })
    }
    return items
  }

  // Pending sections, dispatch and verification retries do not render package
  // artwork. Keep the operation's permission snapshot, without opening icons.
  listInstalledSearchSources(onlyIds?: Set<string>): SourceRuntimeSearchSource[] {
    const items: SourceRuntimeSearchSource[] = []
    if (onlyIds !== undefined) {
      // Migration/replay IDs are exact. A normalized lookup here could select a
      // different source than the one the user picked.
      for (const id of onlyIds) {
        const entry = this.byId.get(id)
        if (entry?.enabled) items.push(this.searchSource(entry))
      }
    } else {
      for (const entry of this.entries) {
        if (entry.enabled) items.push(this.searchSource(entry))
      }
    }
    return items
  }

  private searchSource(entry: SourceRuntimeRegistryEntry): SourceRuntimeSearchSource {
    return {
      sourceId: entry.sourceId,
      displayName: entry.manifestName,
      version: entry.manifestVersion,
      enabled: entry.enabled,
      language: entry.language,
      nsfw: entry.nsfw,
      contentRating: entry.packageContentRating,
      webSessionOrigins: entry.webSessionOrigins ?? [],
      authentication: sourceAuthenticationDescriptor(entry.authentication),
      capabilities: entry.capabilities,
    }
  }

  listInstalledSourceSummaries(): SourceRuntimeRegistryInstalledSourceSummary[] {
    const summaries: SourceRuntimeRegistryInstalledSourceSummary[] = []
    for (let index = 0; index < this.entries.length; index += 1) {
      const entry = this.entries[index]
      if (!entry.enabled) {
        continue
      }
      summaries.push(this.installedSourceSummary(entry))
    }
    return summaries
  }

  installedSourceSummaryForId(sourceId: string): SourceRuntimeRegistryInstalledSourceSummary | undefined {
    const entry = this.lookup(sourceId).entry
    return entry?.enabled ? this.installedSourceSummary(entry) : undefined
  }

  private installedSourceSummary(entry: SourceRuntimeRegistryEntry): SourceRuntimeRegistryInstalledSourceSummary {
    return {
      sourceId: entry.sourceId,
      displayName: entry.manifestName,
      localizedNames: normalizeSourceLocalizedNames(entry.localizedNames),
      presentation: normalizeSourcePresentation(entry.presentation),
      version: entry.manifestVersion,
      wasmByteCount: entry.wasmByteCount,
      importStatus: entry.importStatus,
      networkEnabled: false,
      httpEnabled: false,
      webSessionOrigins: entry.webSessionOrigins ?? [],
      authentication: sourceAuthenticationDescriptor(entry.authentication),
      requiredImageDecodes: sourceRequiredImageDecodes(entry.requiredImageDecodes),
      requestLimits: entry.requestLimits,
      websitePolicy: entry.websitePolicy,
      enabled: entry.enabled,
      language: entry.language,
      nsfw: entry.nsfw,
      contentRating: entry.packageContentRating,
      status: entry.importStatus,
      capabilities: entry.capabilities,
      homepage: normalizeSourceHomepage(entry.packageHomepage),
      description: entry.presentationDescription,
      // Only the host-created URI for a validated package asset reaches
      // presentation. Index metadata remains descriptive and is never a
      // network image request on this installed-source surface.
      icon: sourceRuntimePackageIconUri(entry),
    }
  }

  /** @throws 注册表文件读取或保存失败时向调用方传播。 */
  persistToAppLocalMetadata(metadataPath: string): SourceRuntimeRegistryPersistResult {
    return this.persistEntriesToAppLocalMetadata(metadataPath, this.entries)
  }

  // Entries have already passed register/import validation. Project the same
  // installed subset without re-registering or re-hashing every WASM on each write.
  /** @throws 已安装书源注册表读取或保存失败时向调用方传播。 */
  persistImportedToAppLocalMetadata(metadataPath: string, excludedSourceId?: string): SourceRuntimeRegistryPersistResult {
    const entries = this.entries.filter((entry: SourceRuntimeRegistryEntry): boolean =>
      entry.sourceId !== excludedSourceId && entry.importStatus === 'imported' && entry.archivePath !== undefined)
    return this.persistEntriesToAppLocalMetadata(metadataPath, entries)
  }

  /** @throws 文件不可读或持久化失败时向调用者传播，保留原有回滚路径。 */
  private persistEntriesToAppLocalMetadata(metadataPath: string, entries: SourceRuntimeRegistryEntry[]): SourceRuntimeRegistryPersistResult {
    const paths = entries.map((entry: SourceRuntimeRegistryEntry): string => {
      const path = entry.wasmPath
      return typeof path === 'string' && path.trim().length > 0 ? path : ''
    })
    const byteCounts = entries.map((entry: SourceRuntimeRegistryEntry): number => entry.wasmByteCount)
    // One synchronous bridge call still validates every file with read-only fd/fstat.
    // On any failure retain the original checks below: missing-path/missing-file/
    // length reasons and unreadable/directory exceptions must keep their rollback.
    // Do not replace these checks with a cache or add an await inside this commit.
    if (!NativeSourceRuntime.sourcePackageFilesMatch(paths, byteCounts)) {
      for (let index = 0; index < entries.length; index += 1) {
        const entry = entries[index]
        if (entry.wasmPath === undefined || entry.wasmPath.trim().length === 0) {
          return {
            ok: false,
            reasonCode: 'missing_wasm_path',
            metadataPath,
            persistedSourceCount: 0,
          }
        }
        if (!fs.accessSync(entry.wasmPath)) {
          return {
            ok: false,
            reasonCode: 'wasm_missing',
            metadataPath,
            persistedSourceCount: 0,
          }
        }
        if (readableFileSizeSync(entry.wasmPath) !== entry.wasmByteCount) {
          return {
            ok: false,
            reasonCode: 'wasm_byte_count_mismatch',
            metadataPath,
            persistedSourceCount: 0,
          }
        }
      }
    }

    const metadata: SourceRuntimeRegistryPersistedMetadata = {
      schemaVersion: 1,
      entries: entries.map((entry: SourceRuntimeRegistryEntry) => persistedEntryFromRegistryEntry(entry)),
    }
    if (usesSourceRegistryDatabase(metadataPath)) writeSourceRegistryMetadata(metadataPath, metadata)
    else {
      ensureParentDirSync(metadataPath)
      writeTextSync(metadataPath, JSON.stringify(metadata))
    }
    return {
      ok: true,
      metadataPath,
      persistedSourceCount: metadata.entries.length,
    }
  }

  static reloadFromAppLocalMetadata(metadataPath: string): SourceRuntimeRegistryReloadResult {
    try {
      return SourceRuntimeRegistry.reloadFromMetadata(metadataPath, SourceRuntimeRegistry.readAppLocalMetadata(metadataPath))
    } catch (_err) {
      return reloadFailure('metadata_invalid', metadataPath, new SourceRuntimeRegistry())
    }
  }

  /** @throws 数据库或注册文件读取失败时向调用者传播。 */
  static readAppLocalMetadata(metadataPath: string): SourceRuntimeRegistryPersistedMetadata | undefined {
    if (usesSourceRegistryDatabase(metadataPath)) return readSourceRegistryMetadata(metadataPath)
    return fs.accessSync(metadataPath) ? JSON.parse(readTextSync(metadataPath)) as SourceRuntimeRegistryPersistedMetadata : undefined
  }

  static reloadFromMetadata(metadataPath: string, metadata: SourceRuntimeRegistryPersistedMetadata | undefined): SourceRuntimeRegistryReloadResult {
    const registry = new SourceRuntimeRegistry()
    try {
      if (metadata === undefined) return reloadFailure('metadata_missing', metadataPath, registry)
      if (metadata === null || metadata.schemaVersion !== 1 || !Array.isArray(metadata.entries)) {
        return reloadFailure('metadata_invalid', metadataPath, registry)
      }

      for (let index = 0; index < metadata.entries.length; index += 1) {
        const entry = metadata.entries[index]
        if (entry === undefined || entry === null || Array.isArray(entry) || typeof entry !== 'object') {
          return reloadFailure('metadata_invalid', metadataPath, registry)
        }
        if (persistedEntryShapeInvalid(entry)) {
          return reloadFailure('metadata_invalid', metadataPath, registry)
        }

        const sourceId = normalizeSourceRuntimeSourceId(entry.sourceId)
        if (sourceId.length === 0) {
          return reloadFailure('missing_source_id', metadataPath, registry)
        }
        const wasmPath = entry.wasmPath as string
        if (wasmPath.trim().length === 0) {
          return reloadFailure('missing_wasm_path', metadataPath, registry)
        }
        if (!fs.accessSync(wasmPath)) {
          return reloadFailure('wasm_missing', metadataPath, registry)
        }

        const wasmBytes = readBytesSync(wasmPath)
        if (wasmBytes.byteLength !== entry.wasmByteCount) {
          return reloadFailure('wasm_byte_count_mismatch', metadataPath, registry)
        }
        const manifestPath = installedManifestPath(entry, wasmPath)
        const installedManifest = manifestPath === undefined || entry.manifestId !== sourceId ? undefined :
          readInstalledSourcePackageManifest(manifestPath, wasmPath, wasmBytes, sourceId, entry.manifestVersion)

        const registered = registry.register({
          sourceId,
          route: entry.route,
          importStatus: entry.importStatus,
          manifest: manifestForReload(entry, installedManifest),
          wasmBytes,
          hashOk: entry.hashOk,
          network: entry.network,
          enabled: entry.enabled === false ? false : true,
          capabilities: entry.capabilities,
          manifestPath,
          packageManifestUnavailable: manifestPath !== undefined && installedManifest === undefined,
          wasmPath,
          archivePath: entry.archivePath,
          packageIconPath: entry.packageIconPath,
          catalogOrigin: entry.catalogOrigin,
          sessionStorageIdentity: entry.sessionStorageIdentity,
          packageHomepage: normalizeSourceHomepage(entry.packageHomepage),
          packageAuthor: entry.packageAuthor,
          packageDescription: entry.packageDescription,
          packageContentRating: entry.packageContentRating,
          packageMinAppVersion: entry.packageMinAppVersion,
          webSessionOrigins: entry.webSessionOrigins ?? [],
          authentication: sourceAuthenticationDescriptor(entry.authentication),
          requiredImageDecodes: sourceRequiredImageDecodes(entry.requiredImageDecodes),
          presentationDescription: entry.presentationDescription,
          presentationIcon: entry.presentationIcon,
        })
        if (!registered.ok) {
          return reloadFailure(registered.reasonCode ?? 'metadata_invalid', metadataPath, registry)
        }
      }

      return {
        ok: true,
        metadataPath,
        registry,
        reloadedSourceCount: registry.count(),
      }
    } catch (_err) {
      return reloadFailure('metadata_invalid', metadataPath, registry)
    }
  }
}

export const appSourceRuntimeRegistry: SourceRuntimeRegistry = new SourceRuntimeRegistry()

/** Read the admitted package declaration; never guess chronology from IDs or titles. */
export function sourceChapterOrderFor(sourceId: string | undefined): SourceChapterOrder | undefined {
  return sourceId === undefined ? undefined : appSourceRuntimeRegistry.lookup(sourceId).entry?.chapterOrder
}
