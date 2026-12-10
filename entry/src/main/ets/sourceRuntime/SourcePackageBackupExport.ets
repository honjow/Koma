import { buffer } from '@kit.ArkTS'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { normalizeSourceLocalizedNames } from './SourceLocalizedNames'
import { normalizeSourcePresentation } from './SourcePresentation'
import { LocalSourcePackageManifest, normalizeSourceOperationCapabilityTokens, sourcePackageIconMatchesFileName,
  SOURCE_PACKAGE_WASM_FILE, SOURCE_REPO_PACKAGE_ICON_FILE, SOURCE_REPO_PACKAGE_WASM_FILE } from './SourcePackageImporter'
import { SourceRuntimeRegistryEntry, sourceRuntimePackageIconPath } from './SourceRuntimeRegistry'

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

/** @throws 书源文件读取失败时向调用者传播。 */
export function readBytesSync(path: string): Uint8Array {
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
    if (file !== undefined) {
      try { fs.closeSync(file) } catch (_error) {}
    }
  }
}

export function bytesToExactArrayBuffer(bytes: Uint8Array): ArrayBuffer {
  const exact = new Uint8Array(bytes.byteLength)
  exact.set(bytes)
  return exact.buffer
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

function manifestWasmPathFromRegistryEntry(entry: SourceRuntimeRegistryEntry): string {
  const wasmPath = entry.wasmPath ?? ''
  if (wasmPath.endsWith(SOURCE_REPO_PACKAGE_WASM_FILE)) {
    return SOURCE_REPO_PACKAGE_WASM_FILE
  }
  return SOURCE_PACKAGE_WASM_FILE
}

/** @throws 源包摘要计算失败时向备份或注册表恢复流程传播。 */
export function manifestFromRegistryEntry(entry: SourceRuntimeRegistryEntry): LocalSourcePackageManifest {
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

/** @throws 字节编码失败时向调用者传播。 */
function bytesToBase64(bytes: Uint8Array): string {
  return buffer.from(bytesToExactArrayBuffer(bytes)).toString('base64')
}

/** @throws 摘要计算失败时向调用者传播，不生成替代校验值。 */
export function sha256Hex(bytes: Uint8Array): string {
  const md = cryptoFramework.createMd('SHA256')
  md.updateSync({ data: bytes })
  const digest = md.digestSync().data
  let result = ''
  for (let index = 0; index < digest.length; index += 1) {
    result += digest[index].toString(16).padStart(2, '0')
  }
  return result
}

/** @throws 所选书源包的序列化失败时向备份流程传播。 */
export function exportSourcePackageSnapshot(entries: SourceRuntimeRegistryEntry[]): SourcePackageBackupEntry[] {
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
