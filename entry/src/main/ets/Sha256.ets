import { cryptoFramework } from '@kit.CryptoArchitectureKit'

/** @throws 不支持摘要或创建失败时由调用方终止当前操作，不生成替代身份。 */
export function createSha256(): cryptoFramework.Md {
  return cryptoFramework.createMd('SHA256')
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
  md.updateSync({ data: bytes })
  return digestHex(md.digestSync().data)
}

/** @throws 导入的页面或封面摘要失败时中止匹配。大块数据保留异步计算。 */
export async function sha256HexAsync(bytes: Uint8Array): Promise<string> {
  const md = createSha256()
  await md.update({ data: bytes })
  return digestHex((await md.digest()).data)
}
