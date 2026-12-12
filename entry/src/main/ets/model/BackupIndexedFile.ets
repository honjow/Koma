import { buffer, util } from '@kit.ArkTS'
import { fileIo as fs } from '@kit.CoreFileKit'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'
import { createSha256 } from '../Sha256'
import { BackupJsonStringChunks, writeBackupDocumentJson } from './BackupDocumentJson'
import { AnalyzedBackupPreview, analyzeBackupPreview, isAcceptedDecryptedSchemaVersion,
  isAcceptedPlaintextSchemaVersion } from './BackupPreviewAnalysis'
import { BACKUP_GCM_TAG_BYTES, BACKUP_KDF_SALT_BYTES, BackupEncryptionService } from './BackupEncryptionService'
import { BACKUP_FILE_HEADER_BYTES, BACKUP_INDEXED_FILE_VERSION, allocateBackupFile, BackupFileSummary,
  backupTextFromBytes, collectBackupText, compressBackupJson, inflateBackupGzip, isIndexedBackupFile,
  readBackupFileHeader } from './BackupFileFormat'
import { BackupGzipReader, compressBackupGzipFromText, MAX_BACKUP_GZIP_BYTES } from './BackupGzipStream'
import { BACKUP_ATTACHMENT_FIELDS, BackupAttachmentSink, readBackupRestoreJson } from './LegacyBackupPreview'

const SUMMARY_SLOT = 0
const DATA_SLOT = 1
const ATTACHMENT_SLOT = 2
const SLOT_COUNT = 3
const SHA256_BYTES = 32
const NONCE_SEED_BYTES = 8
const SALT_OFFSET = BACKUP_FILE_HEADER_BYTES
const NONCE_SEED_OFFSET = SALT_OFFSET + BACKUP_KDF_SALT_BYTES
const TABLE_OFFSET = NONCE_SEED_OFFSET + NONCE_SEED_BYTES
const SLOT_BYTES = 4 + SHA256_BYTES
const INDEX_BYTES = TABLE_OFFSET + SLOT_COUNT * SLOT_BYTES
const MAX_SUMMARY_BYTES = 8 * 1024 * 1024
const RESTORE_CHUNK_CHARS = 64 * 1024
// Some v2 writers emitted an empty gzip member when the attachment object had no fields.
const LEGACY_EMPTY_ATTACHMENT = new Uint8Array([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0])
// Gzip for '{}'. Keep an empty attachment section independent of device compression.
const EMPTY_ATTACHMENT_OBJECT = new Uint8Array([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 2, 255, 171, 174, 5, 0, 67, 191, 166, 163, 2, 0, 0, 0])

/** The index is a snapshot of the exact directory the user previewed. It binds
 * every plain section by digest and every encrypted section by associated data. */
export class IndexedBackupReference {
  readonly length: number
  readonly path: string
  readonly index: ArrayBuffer
  readonly header: BackupFileSummary
  readonly key?: cryptoFramework.SymKey

  constructor(path: string, index: ArrayBuffer, length: number, header: BackupFileSummary, key?: cryptoFramework.SymKey) {
    this.path = path
    this.index = index
    this.length = length
    this.header = header
    this.key = key
  }
}

export interface IndexedBackupPreview {
  reference: IndexedBackupReference
  details: AnalyzedBackupPreview
}

function slotOffset(slot: number): number {
  return TABLE_OFFSET + slot * SLOT_BYTES
}

/** @throws 摘要计算失败时向备份校验流程传播。 */
function digest(bytes: ArrayBuffer): Uint8Array {
  const sha = createSha256()
  sha.updateSync({ data: new Uint8Array(bytes) })
  return sha.digestSync().data
}

function sameBytes(a: Uint8Array, b: Uint8Array): boolean {
  if (a.byteLength !== b.byteLength) return false
  for (let i = 0; i < a.byteLength; i++) if (a[i] !== b[i]) return false
  return true
}

function sectionNonce(index: ArrayBuffer, slot: number): Uint8Array {
  const nonce = new ArrayBuffer(12)
  new Uint8Array(nonce).set(new Uint8Array(index, NONCE_SEED_OFFSET, NONCE_SEED_BYTES))
  new DataView(nonce).setUint32(NONCE_SEED_BYTES, slot)
  return new Uint8Array(nonce)
}

function sectionAad(index: ArrayBuffer, slot: number): Uint8Array {
  const aad = new ArrayBuffer(INDEX_BYTES + 4)
  new Uint8Array(aad).set(new Uint8Array(index, 0, INDEX_BYTES))
  new DataView(aad).setUint32(INDEX_BYTES, slot)
  return new Uint8Array(aad)
}

/** Keep the business document schema and restoration rules independent of the
 * container. Preview IDs and counts stay in a small, separately readable section.
 * @throws 数据验证、压缩或加密失败时向备份流程传播。 */
export async function writeIndexedBackup(document: Record<string, Object>, exportedAt: number,
  passphrase?: string): Promise<ArrayBuffer> {
  const encrypted = passphrase !== undefined
  const data: Record<string, Object> = {}
  const attachments: Record<string, Object> = {}
  let hasAttachmentItems = false
  for (const name of Object.keys(document)) {
    if (!encrypted && name === 'sensitiveData') continue
    if (BACKUP_ATTACHMENT_FIELDS.includes(name)) {
      const value = document[name]
      attachments[name] = value
      if (value !== undefined && (!Array.isArray(value) || value.length > 0)) hasAttachmentItems = true
    } else {
      data[name] = document[name]
    }
  }
  const previewFields: Record<string, Object> = {}
  for (const name of Object.keys(data)) previewFields[name] = data[name]
  if (typeof data['libraryStore'] === 'string') previewFields['libraryStore'] = new BackupJsonStringChunks([data['libraryStore'] as string])
  if (typeof data['readingProgress'] === 'string') previewFields['readingProgress'] = new BackupJsonStringChunks([data['readingProgress'] as string])
  const sourceCount = Array.isArray(attachments['sourcePackages']) ? (attachments['sourcePackages'] as Object[]).length : 0
  const preview = await analyzeBackupPreview(previewFields, encrypted, true, sourceCount)
  const summaryText = JSON.stringify(preview)
  if (summaryText.length > MAX_SUMMARY_BYTES) throw new Error('backup_invalid_content_size')
  const summary = await compressBackupJson(summaryText)
  if (new DataView(summary).getUint32(summary.byteLength - 4, true) > MAX_SUMMARY_BYTES) {
    throw new Error('backup_invalid_content_size')
  }
  const compressedAttachments = hasAttachmentItems ? await compressBackupGzipFromText(
    (write: (part: string) => Promise<void>): Promise<void> => writeBackupDocumentJson(attachments, write)) :
    EMPTY_ATTACHMENT_OBJECT.buffer.slice(0)
  const compressedData = await compressBackupGzipFromText(
    (write: (part: string) => Promise<void>): Promise<void> => writeBackupDocumentJson(data, write))
  const sections: ArrayBuffer[] = [summary, compressedData, compressedAttachments]
  const tagBytes = encrypted ? BACKUP_GCM_TAG_BYTES : 0
  let bodySize = INDEX_BYTES - BACKUP_FILE_HEADER_BYTES
  for (let slot = 0; slot < sections.length; slot++) {
    const size = sections[slot].byteLength + tagBytes
    if (!sectionSizeIsValid(size, slot)) throw new Error('backup_invalid_content_size')
    bodySize += size
  }
  const output = allocateBackupFile({ exportedAt, encrypted }, bodySize, BACKUP_INDEXED_FILE_VERSION)
  const view = new DataView(output)
  const target = new Uint8Array(output)
  const encryption = new BackupEncryptionService()
  if (encrypted) {
    target.set(encryption.newSectionSeed(BACKUP_KDF_SALT_BYTES), SALT_OFFSET)
    target.set(encryption.newSectionSeed(NONCE_SEED_BYTES), NONCE_SEED_OFFSET)
  }
  for (let slot = 0; slot < sections.length; slot++) {
    const section = sections[slot]
    view.setUint32(slotOffset(slot), section.byteLength + tagBytes)
    if (!encrypted) target.set(digest(section), slotOffset(slot) + 4)
  }
  const index = output.slice(0, INDEX_BYTES)
  const key = passphrase === undefined ? undefined : await encryption.deriveSectionKey(passphrase,
    new Uint8Array(index, SALT_OFFSET, BACKUP_KDF_SALT_BYTES))
  let offset = INDEX_BYTES
  for (let slot = 0; slot < sections.length; slot++) {
    const section = sections[slot]
    const bytes = key === undefined ? new Uint8Array(section) :
      await encryption.sealSection(key, sectionNonce(index, slot), sectionAad(index, slot), section)
    if (bytes.byteLength !== view.getUint32(slotOffset(slot))) throw new Error('backup_file_write_incomplete')
    target.set(bytes, offset)
    offset += bytes.byteLength
  }
  return output
}

/** @throws 定位失败或分段读取不完整时向调用者传播。 */
async function readSectionBytes(fd: number, offset: number, length: number): Promise<ArrayBuffer> {
  fs.lseek(fd, offset, fs.WhenceType.SEEK_SET)
  const bytes = new ArrayBuffer(length)
  let read = await fs.read(fd, bytes)
  if (read <= 0) throw new Error('backup_file_read_incomplete')
  const target = new Uint8Array(bytes)
  while (read < length) {
    const part = new ArrayBuffer(Math.min(128 * 1024, length - read))
    const count = await fs.read(fd, part)
    if (count <= 0) throw new Error('backup_file_read_incomplete')
    target.set(new Uint8Array(part, 0, count), read)
    read += count
  }
  return bytes
}

function sectionSizeIsValid(size: number, slot: number): boolean {
  const limit = slot === SUMMARY_SLOT ? MAX_SUMMARY_BYTES : MAX_BACKUP_GZIP_BYTES
  return size >= 18 && size <= limit + 256 * 1024
}

/** @throws 文件读取、索引校验或关闭失败时向恢复流程传播。 */
export async function readIndexedBackupReference(path: string): Promise<IndexedBackupReference> {
  const file = await fs.open(path, fs.OpenMode.READ_ONLY)
  try {
    const size = (await fs.stat(file.fd)).size
    if (size < INDEX_BYTES) throw new Error('backup_invalid_file_header')
    const index = await readSectionBytes(file.fd, 0, INDEX_BYTES)
    const header = readBackupFileHeader(index)
    if (header === undefined || !isIndexedBackupFile(index)) throw new Error('backup_invalid_file_header')
    const view = new DataView(index)
    let end = INDEX_BYTES
    for (let slot = 0; slot < SLOT_COUNT; slot++) {
      const size = view.getUint32(slotOffset(slot))
      if (!sectionSizeIsValid(size, slot)) throw new Error('backup_invalid_content_size')
      end += size
    }
    if (end !== size) throw new Error('backup_file_read_incomplete')
    return new IndexedBackupReference(path, index, size, header)
  } finally {
    await fs.close(file)
  }
}

/** @throws 文件被替换、读取或关闭失败时向调用者传播。 */
async function withIndexedFile<T>(reference: IndexedBackupReference, action: (fd: number) => Promise<T>): Promise<T> {
  const file = await fs.open(reference.path, fs.OpenMode.READ_ONLY)
  try {
    const current = await fs.stat(file.fd)
    if (current.size !== reference.length || !sameBytes(new Uint8Array(reference.index),
      new Uint8Array(await readSectionBytes(file.fd, 0, INDEX_BYTES)))) throw new Error('backup_content_invalid')
    return await action(file.fd)
  } finally {
    await fs.close(file)
  }
}

function sectionStart(view: DataView, slot: number): number {
  let offset = INDEX_BYTES
  for (let i = 0; i < slot; i++) offset += view.getUint32(slotOffset(i))
  return offset
}

/** @throws 分段读取、认证或完整性校验失败时中止预览或恢复。 */
async function readCompressedSection(fd: number, reference: IndexedBackupReference, slot: number): Promise<ArrayBuffer> {
  const index = reference.index
  const view = new DataView(index)
  const bytes = await readSectionBytes(fd, sectionStart(view, slot), view.getUint32(slotOffset(slot)))
  let compressed = bytes
  if (reference.header.encrypted) {
    const key = reference.key
    if (key === undefined) throw new Error('backup_decrypt_failed')
    compressed = await new BackupEncryptionService().openSection(key, sectionNonce(index, slot), sectionAad(index, slot), bytes)
  } else if (!sameBytes(digest(bytes), new Uint8Array(index, slotOffset(slot) + 4, SHA256_BYTES))) {
    throw new Error('backup_content_invalid')
  }
  if (slot === SUMMARY_SLOT && (compressed.byteLength < 18 ||
    new DataView(compressed).getUint32(compressed.byteLength - 4, true) > MAX_SUMMARY_BYTES)) {
    throw new Error('backup_invalid_content_size')
  }
  return compressed
}

/** @throws 备份读取、解密或预览校验失败时向选择流程传播。 */
export async function readIndexedBackupPreview(reference: IndexedBackupReference, passphrase?: string): Promise<IndexedBackupPreview> {
  const key = passphrase === undefined ? undefined : await new BackupEncryptionService().deriveSectionKey(passphrase,
    new Uint8Array(reference.index, SALT_OFFSET, BACKUP_KDF_SALT_BYTES))
  const unlocked = new IndexedBackupReference(reference.path, reference.index, reference.length, reference.header, key)
  const bytes = await withIndexedFile(unlocked, async (fd: number): Promise<ArrayBuffer> =>
    inflateBackupGzip(await readCompressedSection(fd, unlocked, SUMMARY_SLOT)))
  const details = JSON.parse(buffer.from(bytes).toString('utf-8')) as AnalyzedBackupPreview
  if (details === null || !Array.isArray(details.comicIds) || !Array.isArray(details.progressComicIds) ||
    details.preview === undefined || details.preview === null || typeof details.preview.schemaVersion !== 'number' ||
    typeof details.encryptionTextKey !== 'string' || !details.comicIds.every((id: string): boolean => typeof id === 'string') ||
    !details.progressComicIds.every((id: string): boolean => typeof id === 'string')) throw new Error('backup_content_invalid')
  const preview = details.preview
  const accepted = reference.header.encrypted ? isAcceptedDecryptedSchemaVersion(preview.schemaVersion) :
    isAcceptedPlaintextSchemaVersion(preview.schemaVersion)
  if (!accepted) throw new Error('backup_version_unsupported')
  const counts: number[] = [preview.libraryItemCount, preview.progressCount, preview.settingsCount, preview.categoryCount,
    preview.downloadQueueCount, preview.trackerMappingCount, preview.sourcePackageCount, preview.sourceSettingsCount]
  if (!counts.every((value: number): boolean => Number.isSafeInteger(value) && value >= 0)) throw new Error('backup_content_invalid')
  // These labels are generated locally; imported summaries cannot select arbitrary resources.
  if (details.encryptionTextKey !== 'backup_encryption_unencrypted_json' &&
    details.encryptionTextKey !== 'backup_encryption_unencrypted_legacy') details.encryptionTextKey = ''
  details.preview.exportedAt = reference.header.exportedAt
  details.preview.encrypted = reference.header.encrypted
  return { reference: unlocked, details }
}

/** @throws 分段读取、验证、解密或解压失败时向恢复流程传播。 */
async function readIndexedRestoreSection(fd: number, reference: IndexedBackupReference, slot: number,
  attachments: BackupAttachmentSink): Promise<BackupJsonStringChunks> {
  const index = new DataView(reference.index)
  const size = index.getUint32(slotOffset(slot))
  const start = sectionStart(index, slot)
  const sha = createSha256()
  // GCM must authenticate an encrypted segment before its contents reach the
  // parser. Ordinary sections can hash and inflate directly from disk.
  const compressed = reference.header.encrypted ? await readCompressedSection(fd, reference, slot) : undefined
  let hashedThrough = 0
  const reader = await BackupGzipReader.open(compressed?.byteLength ?? size,
    async (offset: number, length: number): Promise<ArrayBuffer> => {
      if (compressed !== undefined) return compressed.slice(offset, offset + length)
      const bytes = await readSectionBytes(fd, start + offset, length)
      if (offset <= hashedThrough && hashedThrough < offset + length) {
        sha.updateSync({ data: new Uint8Array(bytes, hashedThrough - offset) })
        hashedThrough = offset + length
      }
      return bytes
    }, 1024 * 1024)
  const decoder = util.TextDecoder.create('utf-8', { ignoreBOM: true })
  let ended = false
  try {
    const document = await readBackupRestoreJson(async (): Promise<string | undefined> => {
      if (ended) return undefined
      const bytes = await reader.next()
      ended = bytes === undefined
      return decoder.decodeToString(bytes ?? new Uint8Array(0), { stream: !ended })
    }, attachments)
    if (compressed === undefined && (hashedThrough !== size || !sameBytes(sha.digestSync().data,
      new Uint8Array(reference.index, slotOffset(slot) + 4, SHA256_BYTES)))) {
      throw new Error('backup_content_invalid')
    }
    return document
  } finally {
    await reader.close()
  }
}

/** @throws 分段读取、验证或解码失败时中止恢复或重新加密。 */
export async function readIndexedBackupDocument(reference: IndexedBackupReference,
  attachments?: BackupAttachmentSink): Promise<BackupJsonStringChunks> {
  return await withIndexedFile(reference, async (fd: number): Promise<BackupJsonStringChunks> => {
    const parts: string[] = ['{']
    const index = new DataView(reference.index)
    const tagBytes = reference.header.encrypted ? BACKUP_GCM_TAG_BYTES : 0
    for (let slot = DATA_SLOT; slot <= ATTACHMENT_SLOT; slot++) {
      if (slot === ATTACHMENT_SLOT && index.getUint32(slotOffset(slot)) === LEGACY_EMPTY_ATTACHMENT.length + tagBytes) {
        const compressed = await readCompressedSection(fd, reference, slot)
        if (sameBytes(new Uint8Array(compressed), LEGACY_EMPTY_ATTACHMENT)) continue
      }
      const section = attachments === undefined ?
        await collectBackupText(backupTextFromBytes(await inflateBackupGzip(await readCompressedSection(fd, reference, slot)))) :
        await readIndexedRestoreSection(fd, reference, slot, attachments)
      if (section.charAt(0) !== '{' || section.charAt(section.length - 1) !== '}') throw new Error('backup_content_invalid')
      if (section.length === 2) continue
      if (parts.length > 1) parts.push(',')
      for (let start = 1; start < section.length - 1; start += RESTORE_CHUNK_CHARS) {
        parts.push(section.slice(start, Math.min(start + RESTORE_CHUNK_CHARS, section.length - 1)))
      }
    }
    parts.push('}')
    return new BackupJsonStringChunks(parts)
  })
}
