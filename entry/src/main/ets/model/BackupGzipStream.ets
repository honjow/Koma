import { buffer } from '@kit.ArkTS'
import { zlib } from '@kit.BasicServicesKit'
import { BackupJsonStringChunks } from './BackupDocumentJson'

const BLOCK_BYTES: number = 128 * 1024
export const MAX_BACKUP_GZIP_BYTES: number = 512 * 1024 * 1024

/** Output views stay valid until the next read. A preview can consume each
 * block before inflating another, including when it skips a large JSON value. */
export class BackupGzipReader {
  readonly expectedBytes: number
  private readonly zip: zlib.Zip
  private readonly stream: zlib.ZStream = {}
  private readonly output: ArrayBuffer
  private readonly blockBytes: number
  private readonly read: (offset: number, length: number) => Promise<ArrayBuffer>
  private readonly size: number
  private input = new ArrayBuffer(0)
  private offset = 0
  private consumed = 0
  private written = 0
  private ended = false

  private constructor(size: number, expected: number, read: (offset: number, length: number) => Promise<ArrayBuffer>,
    blockBytes: number) {
    this.size = size
    this.expectedBytes = expected
    this.read = read
    this.blockBytes = blockBytes
    this.output = new ArrayBuffer(blockBytes)
    this.zip = zlib.createZipSync()
  }

  /** @throws GZIP 输入、大小校验或解压初始化失败时中止备份读取。 */
  static async open(size: number, read: (offset: number, length: number) => Promise<ArrayBuffer>,
    blockBytes: number = BLOCK_BYTES): Promise<BackupGzipReader> {
    if (size < 18) throw new Error('backup_invalid_gzip')
    const header = new Uint8Array(await read(0, 2))
    if (header[0] !== 0x1f || header[1] !== 0x8b) throw new Error('backup_invalid_gzip')
    const expected = new DataView(await read(size - 4, 4)).getUint32(0, true)
    if (expected === 0 || expected > MAX_BACKUP_GZIP_BYTES) throw new Error('backup_invalid_content_size')
    const reader = new BackupGzipReader(size, expected, read, blockBytes)
    if (await reader.zip.inflateInit2(reader.stream, 31) !== zlib.ReturnStatus.OK) throw new Error('backup_invalid_gzip')
    return reader
  }

  /** @throws 输入读取、解压或完整性校验失败时中止备份读取。 */
  async next(): Promise<Uint8Array | undefined> {
    while (!this.ended) {
      if (this.consumed === this.input.byteLength && this.offset < this.size) {
        this.input = await this.read(this.offset, Math.min(this.blockBytes, this.size - this.offset))
        this.offset += this.input.byteLength
        this.consumed = 0
      }
      const current = this.consumed === 0 ? this.input : this.input.slice(this.consumed)
      this.stream.nextIn = current
      this.stream.availableIn = current.byteLength
      this.stream.nextOut = this.output
      this.stream.availableOut = this.output.byteLength
      const last = this.offset === this.size
      const mode = last && current.byteLength === 0 ? zlib.CompressFlushMode.FINISH : zlib.CompressFlushMode.NO_FLUSH
      const status = await this.zip.inflate(this.stream, mode)
      const state = await this.zip.getZStream()
      const count = this.output.byteLength - (state.availableOut ?? this.output.byteLength)
      const used = current.byteLength - (state.availableIn ?? current.byteLength)
      this.written += count
      this.consumed += used
      if (count < 0 || used < 0 || this.written > this.expectedBytes) throw new Error('backup_invalid_gzip')
      if (status === zlib.ReturnStatus.STREAM_END) {
        if (!last || this.consumed !== this.input.byteLength || this.written !== this.expectedBytes) {
          throw new Error('backup_invalid_gzip')
        }
        this.ended = true
      } else if (status !== zlib.ReturnStatus.OK || (count === 0 && used === 0)) {
        throw new Error('backup_invalid_gzip')
      }
      if (count > 0) return new Uint8Array(this.output, 0, count)
    }
    return undefined
  }

  /** @throws 解压流关闭失败时向备份读取方传播。 */
  async close(): Promise<void> {
    await this.zip.inflateEnd(this.stream)
  }
}

/** @throws 读取、解压或关闭失败时向备份解析流程传播。 */
export async function visitBackupGzip(size: number, read: (offset: number, length: number) => Promise<ArrayBuffer>,
  consume: (bytes: Uint8Array, totalBytes: number) => void): Promise<void> {
  const reader = await BackupGzipReader.open(size, read)
  try {
    for (let bytes = await reader.next(); bytes !== undefined; bytes = await reader.next()) {
      consume(bytes, reader.expectedBytes)
    }
  } finally {
    await reader.close()
  }
}

/** When writing an existing backup format, retain only actual compressed
 * chunks. Do not allocate compressBound for the complete uncompressed JSON.
 * @throws 内容无效、压缩或结束流失败时向备份导出流程传播。 */
export async function compressBackupGzip(text: string | BackupJsonStringChunks): Promise<ArrayBuffer> {
  if (text.length === 0) throw new Error('backup_invalid_content_size')
  return await compressBackupGzipFromText(async (write: (part: string) => Promise<void>): Promise<void> => {
    let start = 0
    while (start < text.length) {
      let end = Math.min(start + BLOCK_BYTES / 4, text.length)
      const boundary = text.charCodeAt(end - 1)
      if (end < text.length && boundary >= 0xd800 && boundary <= 0xdbff) end--
      await write(text.slice(start, end))
      start = end
    }
  })
}

/** Consume each complete UTF-16 chunk before requesting another.
 * @throws 输入、压缩或结束流失败时中止导出，不能将部分数据写入备份。 */
export async function compressBackupGzipFromText(
  writeText: (write: (part: string) => Promise<void>) => Promise<void>): Promise<ArrayBuffer> {
  const zip = zlib.createZipSync()
  const output = new ArrayBuffer(BLOCK_BYTES)
  const stream: zlib.ZStream = {}
  const started = await zip.deflateInit2(stream, zlib.CompressLevel.COMPRESS_LEVEL_DEFAULT_COMPRESSION,
    zlib.CompressMethod.DEFLATED, 31, zlib.MemLevel.MEM_LEVEL_DEFAULT, zlib.CompressStrategy.COMPRESS_STRATEGY_DEFAULT_STRATEGY)
  if (started !== zlib.ReturnStatus.OK) throw new Error('backup_compress_failed')
  const packets: Uint8Array[] = []
  let uncompressed = 0
  let compressed = 0
  const feed = async (input: ArrayBuffer, finishing: boolean): Promise<void> => {
    let consumed = 0
    do {
      const current = consumed === 0 ? input : input.slice(consumed)
      stream.nextIn = current
      stream.availableIn = current.byteLength
      stream.nextOut = output
      stream.availableOut = output.byteLength
      const status = await zip.deflate(stream, finishing ? zlib.CompressFlushMode.FINISH : zlib.CompressFlushMode.NO_FLUSH)
      const state = await zip.getZStream()
      const count = output.byteLength - (state.availableOut ?? output.byteLength)
      const used = current.byteLength - (state.availableIn ?? current.byteLength)
      if (count < 0 || used < 0) throw new Error('backup_compress_failed')
      consumed += used
      if (count > 0) {
        packets.push(new Uint8Array(output.slice(0, count)))
        compressed += count
      }
      if (status === zlib.ReturnStatus.STREAM_END) {
        if (!finishing) throw new Error('backup_compress_failed')
        return
      }
      if (status !== zlib.ReturnStatus.OK || (count === 0 && used === 0)) throw new Error('backup_compress_failed')
    } while (consumed < input.byteLength || finishing)
  }
  try {
    await writeText(async (part: string): Promise<void> => {
      if (part.length === 0) return
      const encoded = buffer.from(part, 'utf-8')
      const input = encoded.buffer.slice(encoded.byteOffset, encoded.byteOffset + encoded.length)
      uncompressed += input.byteLength
      if (uncompressed > MAX_BACKUP_GZIP_BYTES) throw new Error('backup_invalid_content_size')
      await feed(input, false)
    })
    if (uncompressed === 0) throw new Error('backup_invalid_content_size')
    // HarmonyOS needs FINISH in a separate call after all input has been supplied.
    await feed(new ArrayBuffer(0), true)
    const result = new Uint8Array(compressed)
    let offset = 0
    for (const packet of packets) {
      result.set(packet, offset)
      offset += packet.byteLength
    }
    if (compressed < 18 || new DataView(result.buffer).getUint32(compressed - 4, true) !== uncompressed) {
      throw new Error('backup_compress_failed')
    }
    return result.buffer as ArrayBuffer
  } finally {
    await zip.deflateEnd(stream)
  }
}
