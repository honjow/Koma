import { common } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'
import { cert } from '@kit.DeviceCertificateKit'

interface SignedHeader {
  alg: string
  typ: string
  x5c: string[]
  crit?: string[]
}

const IAP_SIGNING_OID = '1.3.6.1.4.1.2011.2.415.1.1'

function derInteger(bytes: Uint8Array): Uint8Array {
  let start = 0
  while (start < bytes.length - 1 && bytes[start] === 0) start++
  const padding = (bytes[start] & 0x80) === 0 ? 0 : 1
  const encoded = new Uint8Array(2 + padding + bytes.length - start)
  encoded[0] = 2
  encoded[1] = encoded.length - 2
  encoded.set(bytes.subarray(start), 2 + padding)
  return encoded
}

// The signed wire format uses fixed-width R and S. The system verifier takes an ASN.1 signature.
export function encodeEs256Signature(bytes: Uint8Array): Uint8Array {
  if (bytes.length !== 64) throw new Error('invalid_iap_signature')
  const r = derInteger(bytes.subarray(0, 32))
  const s = derInteger(bytes.subarray(32))
  const encoded = new Uint8Array(2 + r.length + s.length)
  encoded[0] = 0x30
  encoded[1] = encoded.length - 2
  encoded.set(r, 2)
  encoded.set(s, 2 + r.length)
  return encoded
}

export class HuaweiPurchaseSignature {
  private codec: util.Base64Helper = new util.Base64Helper()
  private encoder: util.TextEncoder = util.TextEncoder.create()

  /** @throws 签名、证书或校验组件失败时向购买校验流程传播，不接受未验证的权益。 */
  async verify<T>(context: common.Context, jws: string): Promise<T> {
    if (typeof jws !== 'string' || jws.length > 131072) throw new Error('invalid_iap_signature')
    const pieces = jws.split('.')
    if (pieces.length !== 3 || !pieces.every((part: string): boolean => /^[A-Za-z0-9_-]+$/.test(part))) {
      throw new Error('invalid_iap_signature')
    }
    const decoder = util.TextDecoder.create('utf-8')
    const header = JSON.parse(decoder.decodeToString(this.codec.decodeSync(pieces[0], util.Type.BASIC_URL_SAFE))) as SignedHeader
    if (header.alg !== 'ES256' || header.typ !== 'JWT' || header.crit !== undefined ||
      !Array.isArray(header.x5c) || header.x5c.length !== 3) throw new Error('invalid_iap_signature')
    const trustedRoot = await context.resourceManager.getRawFileContent('membership/huawei-cbg-root-g2.cer')
    if (this.codec.encodeToStringSync(trustedRoot) !== header.x5c[2]) throw new Error('invalid_iap_certificate')
    const root = await cert.createX509Cert({ data: trustedRoot, encodingFormat: cert.EncodingFormat.FORMAT_DER })
    const leaf = await cert.createX509Cert({
      data: this.codec.decodeSync(header.x5c[0]), encodingFormat: cert.EncodingFormat.FORMAT_DER,
    })
    const intermediate = await cert.createX509Cert({
      data: this.codec.decodeSync(header.x5c[1]), encodingFormat: cert.EncodingFormat.FORMAT_DER,
    })
    const extension = leaf.getExtensionsObject().getOidList(cert.ExtensionOidType.EXTENSION_OID_TYPE_UNCRITICAL)
    if (!extension.data.some((oid: Uint8Array): boolean => decoder.decodeToString(oid).replace(/\0$/, '') === IAP_SIGNING_OID)) {
      throw new Error('invalid_iap_certificate')
    }
    // Only the bundled Huawei IAP root is trusted. Validate the leaf and intermediate before using the leaf key.
    await cert.createX509CertChain([leaf, intermediate, root]).validate({ trustAnchors: [{ CACert: root }] })
    // A certificate-owned key can only be used by X509Cert.verify. Import its DER bytes into CryptoFramework.
    const encodedKey = leaf.getPublicKey().getEncoded()
    const keyPair = await cryptoFramework.createAsyKeyGenerator('ECC256').convertKey(encodedKey, null)
    const verifier = cryptoFramework.createVerify('ECC256|SHA256')
    await verifier.init(keyPair.pubKey)
    const signature = this.codec.decodeSync(pieces[2], util.Type.BASIC_URL_SAFE)
    if (!await verifier.verify({ data: this.encoder.encodeInto(pieces[0] + '.' + pieces[1]) },
      { data: encodeEs256Signature(signature) })) throw new Error('invalid_iap_signature')
    return JSON.parse(decoder.decodeToString(this.codec.decodeSync(pieces[1], util.Type.BASIC_URL_SAFE))) as T
  }
}
