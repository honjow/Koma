import { cryptoFramework } from '@kit.CryptoArchitectureKit'

type DigestAlgorithm = 'SHA256' | 'SHA512'

/** @throws 原生算法不可用时终止计算，不能换用其他算法。 */
function createDigest(algorithm: DigestAlgorithm): cryptoFramework.Md {
  return cryptoFramework.createMd(algorithm)
}

/** @throws 不支持摘要或创建失败时由调用方终止当前操作，不生成替代身份。 */
export function createSha256(): cryptoFramework.Md {
  return createDigest('SHA256')
}

export function digestHex(bytes: Uint8Array): string {
  const parts: string[] = []
  for (const byte of bytes) {
    parts.push(byte.toString(16).padStart(2, '0'))
  }
  return parts.join('')
}

/** 保留调用方传入的字节范围，缓存与会话身份都使用完整小写十六进制。
 * @throws 摘要失败时向调用方传播。 */
export function sha256Hex(bytes: Uint8Array): string {
  const md = createSha256()
  // ArkData snapshots can legitimately be empty (first sync or last visit removed).
  // HarmonyOS rejects an empty update. Finalize the unmodified SHA-256 state
  // so the empty input still has its standard digest and native failures propagate.
  if (bytes.byteLength > 0) md.updateSync({ data: bytes })
  const result = md.digestSync().data
  if (result.length !== 32) throw new Error('invalid_digest_length')
  return digestHex(result)
}

export class AsyncDigest {
  private readonly length: number
  private readonly md: cryptoFramework.Md

  /** @throws 不支持所选算法时终止。 */
  constructor(algorithm: DigestAlgorithm) {
    this.length = algorithm === 'SHA256' ? 32 : 64
    this.md = createDigest(algorithm)
  }

  /** @throws 更新失败时不能继续使用部分摘要。 */
  async update(bytes: Uint8Array): Promise<void> {
    await this.md.update({ data: bytes })
  }

  /** @throws 原生计算失败或摘要长度不完整时终止。 */
  async finish(): Promise<Uint8Array> {
    const bytes = (await this.md.digest()).data
    if (bytes.length !== this.length) throw new Error('invalid_digest_length')
    return bytes
  }
}

/** @throws 页面、封面或私有会话摘要失败时向调用方传播。 */
export async function sha256HexAsync(bytes: Uint8Array): Promise<string> {
  const hash = new AsyncDigest('SHA256')
  await hash.update(bytes)
  return digestHex(await hash.finish())
}
