import { sha256Hex } from '../Sha256'

@Concurrent
export function assembleSourcePackageBytes(chunks: ArrayBuffer[], length: number): Uint8Array {
  const bytes = new Uint8Array(length)
  let offset = 0
  for (const chunk of chunks) {
    bytes.set(new Uint8Array(chunk), offset)
    offset += chunk.byteLength
  }
  return bytes
}

// TaskPool loads transitive imports on its worker. Keep this entry Crypto-only:
// Importer and registry also own platform/UI state and must not be imported here.
// The synchronous restore validator uses the same digest primitive directly.
/** @throws 摘要计算失败时向校验流程传播，不能将未知摘要视为校验通过。 */
@Concurrent
export function computeSourcePackageSha256(bytes: Uint8Array): string {
  const startedAt = Date.now()
  const result = sha256Hex(bytes)
  // Bounded operational evidence only: no paths, source IDs or digest values.
  console.info('[SourcePackageHash] step=digest_done bytes=' + bytes.byteLength +
    ' durationMs=' + Math.max(0, Date.now() - startedAt))
  return result
}
