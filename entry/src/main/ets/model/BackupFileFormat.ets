import { buffer, util } from '@kit.ArkTS'
import { zlib } from '@kit.BasicServicesKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'
import { BackupJsonStringChunks } from './BackupDocumentJson'
import { BackupGzipReader, compressBackupGzip, MAX_BACKUP_GZIP_BYTES } from './BackupGzipStream'

export const BACKUP_FILE_EXTENSION: string = '.komabk'
export const BACKUP_FILE_HEADER_BYTES: number = 16
const BACKUP_FILE_MAGIC: number = 0x4b4f4d41 // KOMA
const BACKUP_FILE_VERSION: number = 1
export const BACKUP_INDEXED_FILE_VERSION: number = 2

export interface BackupFileSummary {
  exportedAt: number
  encrypted: boolean
}

export interface BackupReadFile<T> {
  payload: T
  header?: BackupFileSummary
  fingerprint: string
  size: number
}

export function backupFileExtension(fileName: string): string {
  if (fileName.endsWith(BACKUP_FILE_EXTENSION)) return BACKUP_FILE_EXTENSION
  if (fileName.endsWith('.koma-backup')) return '.koma-backup'
  return fileName.endsWith('.json') ? '.json' : ''
}

/** Public preview metadata lets the list scan a fixed prefix without inflating the library. */
export function readBackupFileHeader(bytes: ArrayBuffer): BackupFileSummary | undefined {
  const view = new DataView(bytes)
  if (bytes.byteLength < 4 || view.getUint32(0) !== BACKUP_FILE_MAGIC) return undefined
  if (bytes.byteLength < BACKUP_FILE_HEADER_BYTES ||
    (view.getUint8(4) !== BACKUP_FILE_VERSION && view.getUint8(4) !== BACKUP_INDEXED_FILE_VERSION) ||
    view.getUint8(5) > 1 || view.getUint16(6) !== 0) {
    throw new Error('backup_invalid_file_header')
  }
  const exportedAt = view.getFloat64(8)
  if (!Number.isSafeInteger(exportedAt) || exportedAt < 0) throw new Error('backup_invalid_file_header')
  return { exportedAt, encrypted: view.getUint8(5) === 1 }
}

export function isIndexedBackupFile(bytes: ArrayBuffer): boolean {
  return readBackupFileHeader(bytes) !== undefined && new DataView(bytes).getUint8(4) === BACKUP_INDEXED_FILE_VERSION
}

function backupUtf8Bytes(text: string): ArrayBuffer {
  const bytes = buffer.from(text, 'utf-8')
  return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.length)
}

/** @throws 内容无效或压缩失败时向备份流程传播。 */
export async function compressBackupJson(text: string | BackupJsonStringChunks): Promise<ArrayBuffer> {
  if (typeof text !== 'string' || text.length > 64 * 1024) return compressBackupGzip(text)
  const input = backupUtf8Bytes(text)
  if (input.byteLength === 0 || input.byteLength > MAX_BACKUP_GZIP_BYTES) throw new Error('backup_invalid_content_size')
  const zip = zlib.createZipSync()
  // compressBound covers the default zlib stream. Reserve the full gzip header and trailer as well.
  const output = new ArrayBuffer(await zip.compressBound(input.byteLength) + 18)
  const stream: zlib.ZStream = { nextIn: input, availableIn: input.byteLength,
    nextOut: output, availableOut: output.byteLength }
  const started = await zip.deflateInit2(stream, zlib.CompressLevel.COMPRESS_LEVEL_DEFAULT_COMPRESSION,
    zlib.CompressMethod.DEFLATED, 31, zlib.MemLevel.MEM_LEVEL_DEFAULT,
    zlib.CompressStrategy.COMPRESS_STRATEGY_DEFAULT_STRATEGY)
  if (started !== zlib.ReturnStatus.OK) throw new Error('backup_compress_failed')
  try {
    const result = await zip.deflate(stream, zlib.CompressFlushMode.FINISH)
    const state = await zip.getZStream()
    const size = state.totalOut ?? 0
    if (result !== zlib.ReturnStatus.STREAM_END || state.availableIn !== 0 || size < 18 || size > output.byteLength) {
      throw new Error('backup_compress_failed')
    }
    return output.slice(0, size)
  } finally {
    await zip.deflateEnd(stream)
  }
}

/** @throws 备份解压失败时向恢复流程传播。 */
export async function decompressBackupJson(input: ArrayBuffer): Promise<string> {
  return buffer.from(await inflateBackupGzip(input)).toString('utf-8')
}

/** @throws 备份格式无效或解压失败时向恢复流程传播。 */
export async function inflateBackupGzip(input: ArrayBuffer): Promise<ArrayBuffer> {
  const bytes = new Uint8Array(input)
  if (bytes.byteLength < 18 || bytes[0] !== 0x1f || bytes[1] !== 0x8b) throw new Error('backup_invalid_gzip')
  const size = new DataView(input).getUint32(bytes.byteLength - 4, true)
  if (size === 0 || size > MAX_BACKUP_GZIP_BYTES) throw new Error('backup_invalid_content_size')
  const output = new ArrayBuffer(size)
  const stream: zlib.ZStream = { nextIn: input, availableIn: bytes.byteLength, nextOut: output, availableOut: size }
  const zip = zlib.createZipSync()
  if (await zip.inflateInit2(stream, 31) !== zlib.ReturnStatus.OK) throw new Error('backup_invalid_gzip')
  try {
    const result = await zip.inflate(stream, zlib.CompressFlushMode.FINISH)
    const state = await zip.getZStream()
    if (result !== zlib.ReturnStatus.STREAM_END || state.availableIn !== 0 || state.totalOut !== size) {
      throw new Error('backup_invalid_gzip')
    }
    return output
  } finally {
    await zip.inflateEnd(stream)
  }
}

/** @throws 备份压缩失败时向调用方传播，不能生成不完整的备份。 */
export async function encodeBackupFile(payload: string | BackupJsonStringChunks, summary: BackupFileSummary): Promise<ArrayBuffer> {
  // The encryption service compresses plaintext before encryption.
  const body = summary.encrypted ? backupUtf8Bytes(typeof payload === 'string' ? payload : payload.slice(0, payload.length)) :
    await compressBackupJson(payload)
  const output = allocateBackupFile(summary, body.byteLength)
  new Uint8Array(output, BACKUP_FILE_HEADER_BYTES).set(new Uint8Array(body))
  return output
}

export function allocateBackupFile(summary: BackupFileSummary, bodySize: number, version: number = BACKUP_FILE_VERSION): ArrayBuffer {
  const output = new ArrayBuffer(BACKUP_FILE_HEADER_BYTES + bodySize)
  const view = new DataView(output)
  view.setUint32(0, BACKUP_FILE_MAGIC)
  view.setUint8(4, version)
  view.setUint8(5, summary.encrypted ? 1 : 0)
  view.setFloat64(8, summary.exportedAt)
  return output
}

/** @throws 备份格式无效或解码失败时向恢复流程传播。 */
export async function decodeBackupFile(bytes: ArrayBuffer): Promise<string> {
  const summary = readBackupFileHeader(bytes)
  if (summary === undefined) return buffer.from(bytes).toString('utf-8')
  if (bytes.byteLength <= BACKUP_FILE_HEADER_BYTES) throw new Error('backup_invalid_file_header')
  if (summary.encrypted) {
    return buffer.from(bytes, BACKUP_FILE_HEADER_BYTES, bytes.byteLength - BACKUP_FILE_HEADER_BYTES).toString('utf-8')
  }
  return decompressBackupJson(bytes.slice(BACKUP_FILE_HEADER_BYTES))
}

/** Read the selected restore payload in chunks. Legacy encrypted JSON still
 * uses the existing envelope and is assembled only when the password is used.
 * @throws 所选文件读取或解压失败时向恢复流程传播。 */
export async function readBackupRestorePayload(path: string): Promise<BackupReadFile<BackupJsonStringChunks>> {
  return await readBackupFileText(path, collectBackupText)
}

export async function collectBackupText(next: () => Promise<string | undefined>): Promise<BackupJsonStringChunks> {
  const parts: string[] = []
  for (let part = await next(); part !== undefined; part = await next()) parts.push(part)
  return new BackupJsonStringChunks(parts)
}

/** Decode authenticated bytes in bounded pieces, including split UTF-8 sequences. */
export function backupTextFromBytes(bytes: ArrayBuffer): () => Promise<string | undefined> {
  const decoder = util.TextDecoder.create('utf-8', { ignoreBOM: true })
  let offset = 0
  return async (): Promise<string | undefined> => {
    if (offset >= bytes.byteLength) return undefined
    const length = Math.min(128 * 1024, bytes.byteLength - offset)
    const block = new Uint8Array(bytes, offset, length)
    offset += length
    return decoder.decodeToString(block, { stream: offset < bytes.byteLength })
  }
}

/** Share the file identity and decoded stream between full restore and projected preview.
 * @throws 文件读取、摘要、解码或关闭失败时向调用者传播。 */
export async function readBackupFileText<T>(path: string,
  consume: (next: () => Promise<string | undefined>) => Promise<T>, blockBytes: number = 128 * 1024): Promise<BackupReadFile<T>> {
  const file = await fs.open(path, fs.OpenMode.READ_ONLY)
  try {
    const size = (await fs.stat(file.fd)).size
    const digest = cryptoFramework.createMd('SHA256')
    let hashedThrough = 0
    const read = async (offset: number, length: number): Promise<ArrayBuffer> => {
      fs.lseek(file.fd, offset, fs.WhenceType.SEEK_SET)
      const bytes = new ArrayBuffer(length)
      let done = await fs.read(file.fd, bytes)
      if (done <= 0) throw new Error('backup_file_read_incomplete')
      const result = new Uint8Array(bytes)
      while (done < length) {
        const chunk = new ArrayBuffer(length - done)
        const count = await fs.read(file.fd, chunk)
        if (count <= 0) throw new Error('backup_file_read_incomplete')
        result.set(new Uint8Array(chunk, 0, count), done)
        done += count
      }
      return result.buffer as ArrayBuffer
    }
    const readContent = async (offset: number, length: number): Promise<ArrayBuffer> => {
      const bytes = await read(offset, length)
      // The header and gzip trailer are inspected separately. Hash each byte
      // once, in the same order as the input used to decode the backup.
      if (offset <= hashedThrough && hashedThrough < offset + length) {
        digest.updateSync({ data: new Uint8Array(bytes, hashedThrough - offset) })
        hashedThrough = offset + length
      }
      return bytes
    }
    const prefix = await read(0, Math.min(size, BACKUP_FILE_HEADER_BYTES))
    const header = readBackupFileHeader(prefix)
    const start = header === undefined ? 0 : BACKUP_FILE_HEADER_BYTES
    if (size <= start) throw new Error('backup_invalid_file_header')
    if (header !== undefined) {
      digest.updateSync({ data: new Uint8Array(prefix) })
      hashedThrough = start
    }
    const decoder = util.TextDecoder.create('utf-8', { ignoreBOM: true })
    const gzip = header !== undefined && !header.encrypted ? await BackupGzipReader.open(size - start,
      (offset: number, length: number): Promise<ArrayBuffer> => readContent(start + offset, length), blockBytes) : undefined
    let offset = start
    let ended = false
    const next = async (): Promise<string | undefined> => {
      if (ended) return undefined
      let bytes: Uint8Array | undefined
      if (gzip !== undefined) {
        bytes = await gzip.next()
      } else if (offset < size) {
        bytes = new Uint8Array(await readContent(offset, Math.min(blockBytes, size - offset)))
        offset += bytes.byteLength
      }
      ended = bytes === undefined
      return decoder.decodeToString(bytes ?? new Uint8Array(0), { stream: !ended })
    }
    try {
      const payload = await consume(next)
      if (!ended || hashedThrough !== size) throw new Error('backup_file_read_incomplete')
      const fingerprint = Array.from(digest.digestSync().data)
        .map((value: number): string => value.toString(16).padStart(2, '0')).join('')
      return { payload, header, fingerprint, size }
    } finally {
      await gzip?.close()
    }
  } finally {
    await fs.close(file)
  }
}

/** @throws 文件读取不完整或关闭失败时向调用者传播。 */
export async function readBackupBytes(path: string, limit?: number): Promise<ArrayBuffer> {
  // Opening the descriptor also works for a persisted DocumentViewPicker URI.
  const file = await fs.open(path, fs.OpenMode.READ_ONLY)
  try {
    const stat = await fs.stat(file.fd)
    const size = limit === undefined ? stat.size : Math.min(stat.size, limit)
    const data = new ArrayBuffer(size)
    if (size === 0) return data
    let offset = await fs.read(file.fd, data)
    const bytes = new Uint8Array(data)
    while (offset < size) {
      const rest = new ArrayBuffer(Math.min(65536, size - offset))
      const count = await fs.read(file.fd, rest)
      if (count <= 0) throw new Error('backup_file_read_incomplete')
      bytes.set(new Uint8Array(rest, 0, count), offset)
      offset += count
    }
    return data
  } finally {
    await fs.close(file)
  }
}

/** @throws 文件写入不完整、同步或关闭失败时向调用者传播。 */
export async function writeBackupBytes(path: string, bytes: ArrayBuffer): Promise<void> {
  const file = await fs.open(path, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
  await writeOpenedBackup(file, bytes)
}

/** @throws 写入、同步或关闭失败时拒绝本次写入，调用方不得发布临时文件。 */
async function writeOpenedBackup(file: fs.File, bytes: ArrayBuffer): Promise<void> {
  try {
    if (await fs.write(file.fd, bytes) !== bytes.byteLength) throw new Error('backup_file_write_incomplete')
    await fs.fsync(file.fd)
  } finally {
    await fs.close(file)
  }
}

/** @throws 临时文件创建、写入或改名失败时向备份任务传播，不能继续清理旧备份。 */
export async function publishBackupFile(path: string, bytes: ArrayBuffer): Promise<void> {
  const temporary = `${path}.${util.generateRandomUUID(true)}.tmp`
  // The live backup changes only at rename, and cleanup owns only files created here.
  const file = await fs.open(temporary, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE)
  try {
    await writeOpenedBackup(file, bytes)
    await fs.rename(temporary, path)
  } catch (error) {
    try { await fs.unlink(temporary) } catch (_error) {}
    throw error as Error
  }
}
