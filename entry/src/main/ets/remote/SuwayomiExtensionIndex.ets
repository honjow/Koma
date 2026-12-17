import { buffer, JSON as ArkJSON } from '@kit.ArkTS'
import { inflateBackupGzip } from '../model/BackupFileFormat'
import { MihonProtoReader } from '../model/MihonProtoReader'

// Only a mapping. Never use a download URL, display name or install command
// from the document. The configured server supplies and installs its own offer.
export interface IndexedExtension {
  pkg: string
  code: string
  sources: string[]
}

interface JsonSource { id: string | number | bigint }
interface JsonExtension {
  packageName?: string
  pkg?: string
  code?: number | bigint | string
  versionCode?: number | bigint | string
  sources?: JsonSource[]
}
interface JsonIndex {
  extensionList?: JsonIndex
  extensions?: JsonExtension[]
}

/** @throws Invalid JSON or data types invalidate the whole store. */
function jsonPackages(bytes: Uint8Array): IndexedExtension[] {
  const document = ArkJSON.parse(buffer.from(bytes).toString('utf-8'), undefined,
    { bigIntMode: ArkJSON.BigIntMode.PARSE_AS_BIGINT }) as JsonIndex | JsonExtension[]
  const rows = Array.isArray(document) ? document : (document.extensionList ?? document).extensions
  if (!Array.isArray(rows)) throw new Error('invalid_extension_list')
  return rows.map((item: JsonExtension): IndexedExtension => {
    return { pkg: item.packageName ?? item.pkg ?? '', code: String(item.versionCode ?? item.code ?? ''),
      sources: (item.sources ?? []).map((source: JsonSource): string => String(source.id)) }
  })
}

// Suwayomi NetworkExtensionStore, field 101 (embedded) or a separate
// ExtensionList. A multi-language APK has one field 8 per source.
/** @throws Malformed fields and invalid package strings invalidate the whole store. */
function protobufPackages(bytes: Uint8Array, separate: boolean): IndexedExtension[] {
  let list = new MihonProtoReader(bytes)
  if (!separate) {
    let found: MihonProtoReader | undefined
    while (list.hasNext()) {
      if (list.field() === 101 && !found) found = list.message()
      else list.skip()
    }
    if (!found) throw new Error('missing_extension_list')
    list = found
  }
  const packages: IndexedExtension[] = []
  while (list.hasNext()) {
    if (list.field() !== 1) { list.skip(); continue }
    const item = list.message()
    const row: IndexedExtension = { pkg: '', code: '', sources: [] }
    while (item.hasNext()) {
      switch (item.field()) {
        case 2: row.pkg = item.string(); break
        case 5: row.code = item.id(); break
        case 8: {
          const source = item.message()
          while (source.hasNext()) {
            if (source.field() === 1) row.sources.push(source.id())
            else source.skip()
          }
          break
        }
        default: item.skip()
      }
    }
    packages.push(row)
  }
  return packages
}

export const INDEX_LIMIT: number = 8 * 1024 * 1024

/** @throws A truncated, oversized or unknown catalogue cannot authorize a match. */
export async function decodeExtensionIndex(body: ArrayBuffer, separate: boolean): Promise<IndexedExtension[]> {
  if (!body.byteLength || body.byteLength > INDEX_LIMIT) throw new Error('invalid_extension_index_size')
  let bytes = new Uint8Array(body)
  if (bytes[0] === 31 && bytes[1] === 139) {
    if (body.byteLength < 18 || new DataView(body).getUint32(body.byteLength - 4, true) > INDEX_LIMIT) {
      throw new Error('invalid_extension_index_size')
    }
    bytes = new Uint8Array(await inflateBackupGzip(body))
  }
  let start = 0
  while (bytes[start] === 32 || bytes[start] === 10 || bytes[start] === 13 || bytes[start] === 9) start++
  // A protobuf list also starts with 0x0a. Its length byte is not a JSON token.
  if (bytes[start] === 91 || bytes[start] === 123) {
    try { return jsonPackages(bytes) } catch (error) {
      if (!separate) throw error as Error
    }
  }
  return protobufPackages(bytes, separate)
}
