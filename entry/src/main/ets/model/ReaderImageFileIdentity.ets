import { taskpool } from '@kit.ArkTS'
import { fileIo } from '@kit.CoreFileKit'
import { createSha256, digestHex } from '../Sha256'

// The processing/cache identity remains content-based. Reading a whole original
// and hashing it is preparation work, including when a derivative is cached.
/** @throws 图片读取或摘要计算失败时由调用方决定回退或终止翻译。 */
@Concurrent
export function readerImageFileSha256Worker(path: string): string {
  const digest = createSha256()
  const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY)
  try {
    const buffer = new ArrayBuffer(256 * 1024)
    while (true) {
      const read = fileIo.readSync(file.fd, buffer, { length: buffer.byteLength })
      if (read <= 0) break
      digest.updateSync({ data: new Uint8Array(buffer, 0, read) })
    }
    return digestHex(digest.digestSync().data)
  } finally {
    fileIo.closeSync(file)
  }
}

/** @throws 后台图片摘要任务失败时向处理调用方传播。 */
export function readerImageFileSha256(path: string): Promise<string> {
  return taskpool.execute(readerImageFileSha256Worker, path) as Promise<string>
}
