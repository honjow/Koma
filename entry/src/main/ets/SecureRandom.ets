import { cryptoFramework } from '@kit.CryptoArchitectureKit'

/** @throws 随机源不可用或返回长度不符时终止操作，不补零或复用旧值 */
export function secureRandomBytes(length: number): Uint8Array {
  const bytes = cryptoFramework.createRandom().generateRandomSync(length).data
  if (bytes.byteLength !== length) throw new Error('secure_random_length_mismatch')
  return bytes
}
