import { fileIo as fs } from '@kit.CoreFileKit'
import { zlib } from '@kit.BasicServicesKit'
import { SOURCE_REQUIRED_IMAGE_INPUT_MAX_BYTES, SOURCE_REQUIRED_IMAGE_GZIP_MAX_BYTES,
  SOURCE_REQUIRED_IMAGE_RGBA_MAX_BYTES } from './SourceRequiredImageDecodeLimits'

/** Copy full packed RGBA scanlines using the fixed upstream reverse-stripe contract. */
export function restoreJmStripePixels(pixels: ArrayBuffer, width: number, height: number, rows: number): ArrayBuffer {
  if (!Number.isInteger(width) || !Number.isInteger(height) || width < 1 || height < 1 ||
    !Number.isInteger(rows) || rows < 2 || rows > 20 || rows % 2 !== 0 ||
    width * height * 4 > SOURCE_REQUIRED_IMAGE_RGBA_MAX_BYTES || pixels.byteLength !== width * height * 4) {
    throw new Error('source_required_decode_dimensions')
  }
  const input = new Uint8Array(pixels)
  const output = new Uint8Array(pixels.byteLength)
  const line = width * 4
  const size = Math.floor(height / rows)
  const remainder = height % rows
  for (let i = 0; i < rows; i += 1) {
    const count = size + (i === 0 ? remainder : 0)
    const srcY = height - size * (i + 1) - remainder
    const dstY = size * i + (i === 0 ? 0 : remainder)
    output.set(input.subarray(srcY * line, (srcY + count) * line), dstY * line)
  }
  return output.buffer as ArrayBuffer
}

/** @throws 数据无效或解压失败时向源图片处理流程传播，不使用未还原的输入。 */
export async function inflateSourceGzip(bytes: ArrayBuffer): Promise<ArrayBuffer> {
  const raw = new Uint8Array(bytes)
  if (raw.length < 18) throw new Error('source_required_decode_gzip')
  const n = raw.length
  const expected = (raw[n - 4] | raw[n - 3] << 8 | raw[n - 2] << 16 | raw[n - 1] << 24) >>> 0
  if (expected === 0 || expected > SOURCE_REQUIRED_IMAGE_GZIP_MAX_BYTES) throw new Error('source_required_decode_gzip_size')
  const output = new ArrayBuffer(expected)
  const stream: zlib.ZStream = { nextIn: bytes, availableIn: bytes.byteLength, nextOut: output, availableOut: expected }
  const zip = zlib.createZipSync()
  const initialized = await zip.inflateInit2(stream, 31)
  if (initialized !== zlib.ReturnStatus.OK) throw new Error('source_required_decode_gzip_init')
  try {
    const status = await zip.inflate(stream, zlib.CompressFlushMode.FINISH)
    const state = await zip.getZStream()
    if (status !== zlib.ReturnStatus.STREAM_END || state.totalOut !== expected || state.availableIn !== 0) {
      throw new Error('source_required_decode_gzip_incomplete')
    }
    return output
  } finally { await zip.inflateEnd(stream) }
}

/** @throws 图片读取、大小校验或关闭文件失败时向任务调用者传播。 */
@Concurrent
export function readSourceImageBytesTask(path: string): ArrayBuffer {
  const file = fs.openSync(path, fs.OpenMode.READ_ONLY)
  try {
    const size = fs.statSync(file.fd).size
    if (size <= 0 || size > SOURCE_REQUIRED_IMAGE_INPUT_MAX_BYTES) throw new Error('source_required_decode_input_size')
    const bytes = new ArrayBuffer(size)
    let read = fs.readSync(file.fd, bytes)
    if (read <= 0 || read > size) throw new Error('source_required_decode_incomplete')
    // Required decoding must receive the complete input even after a short read.
    while (read < size) {
      const chunk = new ArrayBuffer(Math.min(128 * 1024, size - read))
      const count = fs.readSync(file.fd, chunk)
      if (count <= 0 || count > chunk.byteLength) throw new Error('source_required_decode_incomplete')
      new Uint8Array(bytes, read, count).set(new Uint8Array(chunk, 0, count))
      read += count
    }
    return bytes
  } finally { fs.closeSync(file) }
}
