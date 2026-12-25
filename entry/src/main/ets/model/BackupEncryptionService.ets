import { appDateTime } from '../i18n/AppDateTime'
import { buffer, util } from '@kit.ArkTS'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'
import { secureRandomBytes } from '../SecureRandom'
import { AppStrings } from '../i18n/AppStrings'
import { allocateBackupFile, BACKUP_FILE_HEADER_BYTES, compressBackupJson, inflateBackupGzip } from './BackupFileFormat'
import { BackupJsonStringChunks, parseBackupDocumentJson } from './BackupDocumentJson'

export const BACKUP_ENCRYPTED_KIND: string = 'koma.backup.encrypted'
export const BACKUP_ENCRYPTED_KIND_V1: string = 'koma.backup.encrypted.v1'
export const BACKUP_ENVELOPE_VERSION: number = 1
const BACKUP_COMPRESSED_ENVELOPE_VERSION: number = 2
export const BACKUP_ENCRYPTED_CONTENT_SCHEMA_VERSION: number = 4
export const BACKUP_ENCRYPTION_ALGORITHM: string = 'AES-256-GCM'
export const BACKUP_ENCRYPTION_NATIVE_CIPHER: string = 'AES256|GCM|PKCS7'
export const BACKUP_ENCRYPTION_KEY_ALGORITHM: string = 'AES256'
export const BACKUP_KDF_ID: string = 'PBKDF2-HMAC-SHA-256'
export const BACKUP_KDF_NATIVE_NAME: string = 'PBKDF2|SHA256'
export const BACKUP_KDF_SPEC_NAME: string = 'PBKDF2'
export const BACKUP_KDF_ITERATIONS: number = 600000
export const BACKUP_KDF_SALT_BYTES: number = 32
export const BACKUP_GCM_NONCE_BYTES: number = 12
export const BACKUP_GCM_TAG_BYTES: number = 16
export const BACKUP_PASSPHRASE_MIN_LENGTH: number = 8
export const BACKUP_DECRYPT_FAILURE_CODE: string = 'backup_decrypt_failed'
export const BACKUP_ENVELOPE_FAILURE_CODE: string = 'backup_invalid_encrypted_envelope'
const BACKUP_BASE64_CHUNK_BYTES: number = 48 * 1024 // A multiple of three; only the last chunk can need padding.

export interface BackupEncryptedAad {
  kind: string
  envelopeVersion: number
  contentSchemaVersion: number
  algorithm: string
  kdfId: string
}

export interface BackupEncryptedKdfMetadata {
  id: string
  iterations: number
  salt: string
}

interface BackupEncryptedEnvelopeMetadata {
  kind: string
  envelopeVersion: number
  contentSchemaVersion: number
  createdAt: number
  algorithm: string
  kdf: BackupEncryptedKdfMetadata
  nonce: string
  tag: string
  aad: BackupEncryptedAad
}

export interface BackupEncryptedEnvelopeV1 extends BackupEncryptedEnvelopeMetadata {
  payload: string | BackupJsonStringChunks
}

export interface EncodedEncryptedBackup {
  bytes: ArrayBuffer
  exportedAt: number
}

export interface DecryptedBackup {
  plaintext: ArrayBuffer
  algorithm: string
  kdfId: string
}

export interface BackupEncryptedPublicPreview {
  kind: string
  envelopeVersion: number
  contentSchemaVersion: number
  exportedAt: number
  exportedAtText: string
  algorithm: string
  kdfId: string
}

function bytesToExactArrayBuffer(bytes: Uint8Array): ArrayBuffer {
  const exact = new Uint8Array(bytes.byteLength)
  exact.set(bytes)
  return exact.buffer
}

function utf8Encode(value: string): Uint8Array {
  return new Uint8Array(buffer.from(value, 'utf-8').buffer)
}

function base64UrlEncode(bytes: Uint8Array): string {
  const helper = new util.Base64Helper()
  return helper.encodeToStringSync(bytes)
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/g, '')
}

function base64UrlDecode(value: string): Uint8Array {
  if (!/^[A-Za-z0-9_-]*$/.test(value)) {
    throw new Error(BACKUP_ENVELOPE_FAILURE_CODE)
  }
  let padded = value.replace(/-/g, '+').replace(/_/g, '/')
  while (padded.length % 4 !== 0) {
    padded += '='
  }
  const helper = new util.Base64Helper()
  return helper.decodeSync(padded)
}

export function canonicalBackupJson(value: Object): string {
  if (value === null || Array.isArray(value) || typeof value !== 'object') {
    throw new Error(BACKUP_ENVELOPE_FAILURE_CODE)
  }
  const source = value as Record<string, Object>
  const keys = Object.keys(source).sort()
  const fields: string[] = []
  keys.forEach((key: string) => {
    fields.push(`${JSON.stringify(key)}:${JSON.stringify(source[key])}`)
  })
  return `{${fields.join(',')}}`
}

export function backupEncryptedAad(contentSchemaVersion: number,
  envelopeVersion: number = BACKUP_ENVELOPE_VERSION): BackupEncryptedAad {
  return {
    kind: BACKUP_ENCRYPTED_KIND,
    envelopeVersion,
    contentSchemaVersion,
    algorithm: BACKUP_ENCRYPTION_ALGORITHM,
    kdfId: BACKUP_KDF_ID,
  }
}

function validatePassphrase(passphrase: string): void {
  if (passphrase.length < BACKUP_PASSPHRASE_MIN_LENGTH) {
    throw new Error('backup_passphrase_too_short')
  }
}

function validateEnvelopeShape(envelope: BackupEncryptedEnvelopeV1): void {
  if (envelope.kind !== BACKUP_ENCRYPTED_KIND && envelope.kind !== BACKUP_ENCRYPTED_KIND_V1) {
    throw new Error(BACKUP_ENVELOPE_FAILURE_CODE)
  }
  if ((envelope.envelopeVersion !== BACKUP_ENVELOPE_VERSION &&
    envelope.envelopeVersion !== BACKUP_COMPRESSED_ENVELOPE_VERSION) ||
    envelope.contentSchemaVersion !== BACKUP_ENCRYPTED_CONTENT_SCHEMA_VERSION ||
    envelope.algorithm !== BACKUP_ENCRYPTION_ALGORITHM) {
    throw new Error(BACKUP_ENVELOPE_FAILURE_CODE)
  }
  if (envelope.kdf === undefined || envelope.kdf.id !== BACKUP_KDF_ID ||
    envelope.kdf.iterations < BACKUP_KDF_ITERATIONS) {
    throw new Error(BACKUP_ENVELOPE_FAILURE_CODE)
  }
  if (typeof envelope.kdf.salt !== 'string' || typeof envelope.nonce !== 'string' ||
    typeof envelope.tag !== 'string' ||
    (typeof envelope.payload !== 'string' && !(envelope.payload instanceof BackupJsonStringChunks))) {
    throw new Error(BACKUP_ENVELOPE_FAILURE_CODE)
  }
  const expectedAad = backupEncryptedAad(envelope.contentSchemaVersion, envelope.envelopeVersion)
  if (canonicalBackupJson(envelope.aad as Object) !== canonicalBackupJson(expectedAad as Object)) {
    throw new Error(BACKUP_ENVELOPE_FAILURE_CODE)
  }
}

export function previewEncryptedBackupEnvelope(json: string): BackupEncryptedPublicPreview {
  return encryptedBackupPublicPreview(JSON.parse(json) as BackupEncryptedEnvelopeV1)
}

export interface BackupEncryptedPrefix {
  envelopePrefix: string
  preview: BackupEncryptedPublicPreview
}

/** New encrypted files write the public envelope before the ciphertext. It
 * is enough to ask for the passphrase; authentication still reads the file.
 * @throws 前缀字节解码失败时向备份选择流程传播。 */
export function previewWrittenEncryptedBackupPrefix(bytes: ArrayBuffer, exportedAt: number): BackupEncryptedPrefix | undefined {
  const text = buffer.from(bytes.slice(BACKUP_FILE_HEADER_BYTES)).toString('utf-8')
  const payloadMarker = ',"payload":"'
  const offset = text.indexOf(payloadMarker)
  if (offset < 0) return undefined
  try {
    const metadata = text.substring(0, offset)
    const preview = previewEncryptedBackupEnvelope(metadata + ',"payload":""}')
    if (preview.envelopeVersion !== BACKUP_COMPRESSED_ENVELOPE_VERSION || preview.exportedAt !== exportedAt) return undefined
    return { envelopePrefix: text.substring(0, offset + payloadMarker.length), preview }
  } catch (_error) {
    return undefined
  }
}

export function encryptedBackupPublicPreview(envelope: BackupEncryptedEnvelopeV1): BackupEncryptedPublicPreview {
  validateEnvelopeShape(envelope)
  return {
    kind: envelope.kind,
    envelopeVersion: envelope.envelopeVersion,
    contentSchemaVersion: envelope.contentSchemaVersion,
    exportedAt: envelope.createdAt,
    exportedAtText: envelope.createdAt > 0 ? appDateTime(envelope.createdAt, true) : AppStrings.get('backup_preview_not_provided'),
    algorithm: envelope.algorithm,
    kdfId: envelope.kdf.id,
  }
}

export class BackupEncryptionService {
  /** @throws 口令验证或密钥派生失败时中止备份读取或导出。 */
  async deriveSectionKey(passphrase: string, salt: Uint8Array): Promise<cryptoFramework.SymKey> {
    validatePassphrase(passphrase)
    return await this.deriveKey(passphrase, salt, BACKUP_KDF_ITERATIONS)
  }

  /** @throws 分段加密失败时中止备份导出。 */
  async sealSection(key: cryptoFramework.SymKey, nonce: Uint8Array, aad: Uint8Array,
    compressed: ArrayBuffer): Promise<Uint8Array> {
    return await this.encryptBytes(key, nonce, aad, new Uint8Array(compressed))
  }

  async openSection(key: cryptoFramework.SymKey, nonce: Uint8Array, aad: Uint8Array,
    sealed: ArrayBuffer): Promise<ArrayBuffer> {
    if (sealed.byteLength <= BACKUP_GCM_TAG_BYTES) throw new Error(BACKUP_DECRYPT_FAILURE_CODE)
    const bytes = new Uint8Array(sealed)
    const tagOffset = bytes.byteLength - BACKUP_GCM_TAG_BYTES
    try {
      return bytesToExactArrayBuffer(await this.decryptBytes(key, nonce, aad, bytes.subarray(0, tagOffset), bytes.subarray(tagOffset)))
    } catch (_error) {
      throw new Error(BACKUP_DECRYPT_FAILURE_CODE)
    }
  }

  /** @throws 安全随机数生成失败时中止备份导出。 */
  newSectionSeed(length: number): Uint8Array {
    return this.randomBytes(length)
  }

  /** @throws 密码校验、压缩或加密失败时向导出流程传播，不产生可用备份。 */
  async encryptFile(plaintextBackupJson: string | BackupJsonStringChunks, passphrase: string): Promise<EncodedEncryptedBackup> {
    validatePassphrase(passphrase)
    const salt = this.randomBytes(BACKUP_KDF_SALT_BYTES)
    const nonce = this.randomBytes(BACKUP_GCM_NONCE_BYTES)
    const key = await this.deriveKey(passphrase, salt, BACKUP_KDF_ITERATIONS)
    const aad = backupEncryptedAad(BACKUP_ENCRYPTED_CONTENT_SCHEMA_VERSION, BACKUP_COMPRESSED_ENVELOPE_VERSION)
    const compressed = await compressBackupJson(plaintextBackupJson)
    const cipherWithTag = await this.encryptBytes(key, nonce, utf8Encode(canonicalBackupJson(aad as Object)),
      new Uint8Array(compressed))
    const tagOffset = cipherWithTag.length - BACKUP_GCM_TAG_BYTES
    const tag = cipherWithTag.subarray(tagOffset)
    const envelope: BackupEncryptedEnvelopeMetadata = {
      kind: BACKUP_ENCRYPTED_KIND,
      envelopeVersion: BACKUP_COMPRESSED_ENVELOPE_VERSION,
      contentSchemaVersion: BACKUP_ENCRYPTED_CONTENT_SCHEMA_VERSION,
      createdAt: Date.now(),
      algorithm: BACKUP_ENCRYPTION_ALGORITHM,
      kdf: {
        id: BACKUP_KDF_ID,
        iterations: BACKUP_KDF_ITERATIONS,
        salt: base64UrlEncode(salt),
      },
      nonce: base64UrlEncode(nonce),
      tag: base64UrlEncode(tag),
      aad,
    }
    // Preserve the JSON envelope on disk, but never allocate a Base64 string for the whole
    // ciphertext. A large shared-heap string can terminate the process before the write.
    const metadata = JSON.stringify(envelope)
    const prefix = utf8Encode(metadata.slice(0, -1) + ',"payload":"')
    const suffix = utf8Encode('"}')
    const payloadSize = Math.ceil(tagOffset * 4 / 3)
    const bytes = allocateBackupFile({ exportedAt: envelope.createdAt, encrypted: true },
      prefix.length + payloadSize + suffix.length)
    const body = new Uint8Array(bytes, BACKUP_FILE_HEADER_BYTES)
    body.set(prefix)
    const helper = new util.Base64Helper()
    let offset = prefix.length
    for (let start = 0; start < tagOffset; start += BACKUP_BASE64_CHUNK_BYTES) {
      const chunk = cipherWithTag.subarray(start, Math.min(tagOffset, start + BACKUP_BASE64_CHUNK_BYTES))
      const encoded = helper.encodeSync(chunk, util.Type.BASIC_URL_SAFE)
      const size = Math.ceil(chunk.length * 4 / 3)
      body.set(encoded.subarray(0, size), offset)
      offset += size
    }
    body.set(suffix, offset)
    console.info('[BackupEncryption] step=encrypt ok=true')
    return { bytes, exportedAt: envelope.createdAt }
  }

  async decrypt(envelopeJson: string | BackupJsonStringChunks, passphrase: string): Promise<DecryptedBackup> {
    validatePassphrase(passphrase)
    let envelope: BackupEncryptedEnvelopeV1
    let plaintext: Uint8Array
    try {
      envelope = await parseBackupDocumentJson(envelopeJson, true, true) as Object as BackupEncryptedEnvelopeV1
      validateEnvelopeShape(envelope)
    } catch (_err) {
      throw new Error(BACKUP_ENVELOPE_FAILURE_CODE)
    }
    try {
      const salt = base64UrlDecode(envelope.kdf.salt)
      const nonce = base64UrlDecode(envelope.nonce)
      const tag = base64UrlDecode(envelope.tag)
      const ciphertext = this.decodeCiphertext(envelope.payload)
      if (salt.length !== BACKUP_KDF_SALT_BYTES || nonce.length !== BACKUP_GCM_NONCE_BYTES ||
        tag.length !== BACKUP_GCM_TAG_BYTES || ciphertext.length === 0) {
        throw new Error(BACKUP_ENVELOPE_FAILURE_CODE)
      }
      const key = await this.deriveKey(passphrase, salt, envelope.kdf.iterations)
      plaintext = await this.decryptBytes(key, nonce, utf8Encode(canonicalBackupJson(envelope.aad as Object)), ciphertext, tag)
    } catch (error) {
      if ((error as Error).message === BACKUP_ENVELOPE_FAILURE_CODE) throw error as Error
      throw new Error(BACKUP_DECRYPT_FAILURE_CODE)
    }
    try {
      const bytes = bytesToExactArrayBuffer(plaintext)
      const document = envelope.envelopeVersion === BACKUP_COMPRESSED_ENVELOPE_VERSION
        ? await inflateBackupGzip(bytes) : bytes
      console.info('[BackupEncryption] step=decrypt ok=true')
      return { plaintext: document, algorithm: envelope.algorithm, kdfId: envelope.kdf.id }
    } catch (_error) { throw new Error('backup_content_invalid') }
  }

  private decodeCiphertext(payload: string | BackupJsonStringChunks): Uint8Array {
    if (typeof payload === 'string') return base64UrlDecode(payload)
    const size = 64 * 1024 // Keep Base64 quartets intact across blocks.
    const output = new Uint8Array(Math.ceil(payload.length * 3 / 4))
    let offset = 0
    for (let start = 0; start < payload.length; start += size) {
      const end = Math.min(start + size, payload.length)
      const chunk = payload.slice(start, end)
      if (end < payload.length && chunk.includes('=')) throw new Error(BACKUP_ENVELOPE_FAILURE_CODE)
      const bytes = base64UrlDecode(chunk)
      output.set(bytes, offset)
      offset += bytes.byteLength
    }
    return output.subarray(0, offset)
  }

  /** @throws 安全随机数生成失败时向调用者传播，不使用替代值。 */
  private randomBytes(length: number): Uint8Array {
    return secureRandomBytes(length)
  }

  /** @throws 密钥派生失败时向备份加解密流程传播。 */
  private async deriveKey(passphrase: string, salt: Uint8Array, iterations: number): Promise<cryptoFramework.SymKey> {
    const kdf = cryptoFramework.createKdf(BACKUP_KDF_NATIVE_NAME)
    const spec: cryptoFramework.PBKDF2Spec = {
      algName: BACKUP_KDF_SPEC_NAME,
      password: passphrase,
      salt,
      iterations,
      keySize: 32,
    }
    const secret = await kdf.generateSecret(spec)
    return await cryptoFramework.createSymKeyGenerator(BACKUP_ENCRYPTION_KEY_ALGORITHM).convertKey({ data: secret.data })
  }

  /** @throws 初始化或加密失败时向备份流程传播。 */
  private async encryptBytes(
    key: cryptoFramework.SymKey,
    nonce: Uint8Array,
    aad: Uint8Array,
    plaintext: Uint8Array,
  ): Promise<Uint8Array> {
    return this.processGcm(cryptoFramework.CryptoMode.ENCRYPT_MODE, key, nonce, aad, plaintext,
      new Uint8Array(BACKUP_GCM_TAG_BYTES))
  }

  /** @throws 初始化、解密或认证失败时向恢复流程传播。 */
  private async decryptBytes(
    key: cryptoFramework.SymKey,
    nonce: Uint8Array,
    aad: Uint8Array,
    ciphertext: Uint8Array,
    tag: Uint8Array,
  ): Promise<Uint8Array> {
    return this.processGcm(cryptoFramework.CryptoMode.DECRYPT_MODE, key, nonce, aad, ciphertext, tag)
  }

  /** Each section owns a fresh cipher. Encryption appends the tag, decryption receives it separately.
   * @throws 初始化或认证失败时向原加解密入口传播 */
  private async processGcm(mode: cryptoFramework.CryptoMode, key: cryptoFramework.SymKey,
    nonce: Uint8Array, aad: Uint8Array, input: Uint8Array, tag: Uint8Array): Promise<Uint8Array> {
    const cipher = cryptoFramework.createCipher(BACKUP_ENCRYPTION_NATIVE_CIPHER)
    const params: cryptoFramework.GcmParamsSpec = {
      algName: 'GcmParamsSpec',
      iv: { data: nonce },
      aad: { data: aad },
      authTag: { data: tag },
    }
    await cipher.init(mode, key, params)
    return (await cipher.doFinal({ data: input })).data
  }
}
