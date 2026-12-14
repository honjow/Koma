import { util } from '@kit.ArkTS'
import { fileIo as fs } from '@kit.CoreFileKit'
import { BackupJsonStringChunks } from './BackupDocumentJson'

const READ_CHUNK_BYTES = 64 * 1024
const MAX_METADATA_TOKEN_LENGTH = 256
const MAX_JSON_DEPTH = 96

enum MetadataSection {
  Skip,
  Root,
  Kdf,
  Aad,
}

const ROOT_FIELDS: string[] = ['kind', 'schemaVersion', 'exportedAt', 'libraryStore', 'readingProgress',
  'envelopeVersion', 'contentSchemaVersion', 'createdAt', 'algorithm', 'kdf', 'nonce', 'tag', 'aad', 'payload']
const KDF_FIELDS: string[] = ['id', 'iterations', 'salt']
const AAD_FIELDS: string[] = ['kind', 'envelopeVersion', 'contentSchemaVersion', 'algorithm', 'kdfId']
const STRING_TYPE_FIELDS: string[] = ['libraryStore', 'readingProgress', 'nonce', 'tag', 'payload', 'salt']
const RESTORE_PREVIEW_FIELDS: string[] = ['parts', 'kind', 'schemaVersion', 'exportedAt', 'encryption', 'libraryStore',
  'readingProgress', 'settings', 'applicationSettings', 'trackerSyncPreferences', 'downloadQueue', 'trackerMappings',
  'sourceSettings', 'sourceFilterPreferences', 'imageRules', 'bannerFilters', 'envelopeVersion', 'contentSchemaVersion',
  'createdAt', 'algorithm', 'kdf', 'nonce', 'tag', 'aad']

export interface BackupPreviewDocument {
  json: BackupJsonStringChunks
  sourcePackageCount: number
}

export const BACKUP_ATTACHMENT_FIELDS: string[] = ['sourcePackages', 'customCovers', 'enhancedCovers']

export interface BackupAttachmentSink {
  reset(field: string): void
  write(field: string, chunks: string[]): Promise<void>
}

export async function readBackupRestoreJson(next: () => Promise<string | undefined>,
  attachments: BackupAttachmentSink): Promise<BackupJsonStringChunks> {
  return (await new BackupPreviewReader(next).projectRestorePreview(attachments)).json
}

function invalidBackup(): Error {
  return new Error('backup_invalid_legacy_preview')
}

/** Validate the JSON through EOF while retaining only the fields used for listing and retention.
 * The payload values are deliberately unusable for restore. Full restore reads the original file.
 * @throws 打开、读取、解析或关闭失败时向预览调用方传播。 */
export async function readLegacyBackupPreviewJson(path: string): Promise<string> {
  const file = await fs.open(path, fs.OpenMode.READ_ONLY)
  try {
    const data = new ArrayBuffer(READ_CHUNK_BYTES)
    const decoder = util.TextDecoder.create('utf-8', { fatal: true })
    let eof = false
    return await new BackupPreviewReader(async (): Promise<string | undefined> => {
      if (eof) return undefined
      const count = await fs.read(file.fd, data)
      eof = count === 0
      return decoder.decodeToString(new Uint8Array(data, 0, count), { stream: !eof })
    }).read()
  } finally {
    await fs.close(file)
  }
}

export async function projectBackupPreviewJson(next: () => Promise<string | undefined>): Promise<BackupPreviewDocument> {
  try {
    return await new BackupPreviewReader(next).projectRestorePreview()
  } catch (error) {
    if ((error as Error).message === 'backup_invalid_legacy_preview') throw new Error('backup_content_invalid')
    throw error as Error
  }
}

class BackupPreviewReader {
  private readonly next: () => Promise<string | undefined>
  private chunk = ''
  private offset = 0
  private eof = false
  private capture?: string[]
  private captureStart = 0
  private readonly stringDelimiter: RegExp = /["\\\u0000-\u001f]/g

  constructor(next: () => Promise<string | undefined>) {
    this.next = next
  }

  async read(): Promise<string> {
    if (await this.nextToken() !== '{') throw invalidBackup()
    const summary = await this.readObject(MetadataSection.Root, 0)
    if (await this.nextToken() !== '') throw invalidBackup()
    return summary
  }

  /** Retain only fields consulted by restore preview analysis. The scanner still
   * validates skipped values and scans through EOF so the selected file hash is complete. */
  async projectRestorePreview(attachments?: BackupAttachmentSink): Promise<BackupPreviewDocument> {
    if (await this.nextToken() !== '{') throw invalidBackup()
    this.offset++
    const fields = new Map<string, string[]>()
    let sourcePackageCount = 0
    let token = await this.nextToken()
    if (token !== '}') {
      for (;;) {
        if (token !== '"') throw invalidBackup()
        const key = JSON.parse(await this.readString(true)) as string
        if (await this.nextToken() !== ':') throw invalidBackup()
        this.offset++
        const valueToken = await this.nextToken()
        if (attachments !== undefined) {
          if (BACKUP_ATTACHMENT_FIELDS.includes(key)) {
            attachments.reset(key)
            if (valueToken === '[') {
              await this.readArray(1, attachments, key)
              fields.set(key, ['[]'])
            } else {
              fields.set(key, await this.captureValue())
            }
          } else {
            fields.set(key, await this.captureValue())
          }
        } else if (key === 'sourcePackages' && valueToken === '[') {
          sourcePackageCount = await this.readArray(1)
        } else if (key === 'payload') {
          await this.readValue(false, false, MetadataSection.Skip, 1)
          fields.set(key, [valueToken === '"' ? '""' : 'null'])
        } else if (RESTORE_PREVIEW_FIELDS.includes(key)) {
          fields.set(key, await this.captureValue())
        } else {
          if (key === 'sourcePackages') sourcePackageCount = 0
          await this.readValue(false, false, MetadataSection.Skip, 1)
        }
        token = await this.nextToken()
        if (token !== ',') break
        this.offset++
        token = await this.nextToken()
      }
      if (token !== '}') throw invalidBackup()
    }
    this.offset++
    if (await this.nextToken() !== '') throw invalidBackup()
    const parts: string[] = ['{']
    fields.forEach((values: string[], key: string): void => {
      if (parts.length > 1) parts.push(',')
      parts.push(JSON.stringify(key), ':')
      for (const value of values) parts.push(value)
    })
    parts.push('}')
    return { json: new BackupJsonStringChunks(parts), sourcePackageCount }
  }

  private async captureValue(depth: number = 1): Promise<string[]> {
    const parts: string[] = []
    this.capture = parts
    this.captureStart = this.offset
    await this.readValue(false, false, MetadataSection.Skip, depth)
    this.flushCapture()
    this.capture = undefined
    return parts
  }

  private flushCapture(): void {
    if (this.capture !== undefined && this.captureStart < this.offset) {
      this.capture.push(this.chunk.slice(this.captureStart, this.offset))
    }
  }

  private async fill(): Promise<boolean> {
    while (this.offset >= this.chunk.length && !this.eof) {
      this.flushCapture()
      const next = await this.next()
      this.eof = next === undefined
      this.chunk = next ?? ''
      this.offset = 0
      this.captureStart = 0
    }
    return this.offset < this.chunk.length
  }

  private async nextToken(): Promise<string> {
    while (await this.fill()) {
      while (this.offset < this.chunk.length) {
        const char = this.chunk[this.offset]
        if (char !== ' ' && char !== '\t' && char !== '\n' && char !== '\r') return char
        this.offset++
      }
    }
    return ''
  }

  private async readObject(section: MetadataSection, depth: number): Promise<string> {
    this.offset++
    const fields = section === MetadataSection.Skip ? undefined : new Map<string, string>()
    const keys = section === MetadataSection.Root ? ROOT_FIELDS :
      (section === MetadataSection.Kdf ? KDF_FIELDS : (section === MetadataSection.Aad ? AAD_FIELDS : []))
    let next = await this.nextToken()
    if (next !== '}') {
      for (;;) {
        if (next !== '"') throw invalidBackup()
        const rawKey = await this.readString(section !== MetadataSection.Skip)
        const key = section === MetadataSection.Skip ? '' : JSON.parse(rawKey) as string
        if (await this.nextToken() !== ':') throw invalidBackup()
        this.offset++
        const keep = keys.includes(key)
        const child = section === MetadataSection.Root && key === 'kdf' ? MetadataSection.Kdf :
          (section === MetadataSection.Root && key === 'aad' ? MetadataSection.Aad : MetadataSection.Skip)
        const value = await this.readValue(keep, keep && !STRING_TYPE_FIELDS.includes(key), child, depth + 1)
        if (keep) fields?.set(key, value)
        if (!keep && section === MetadataSection.Aad) fields?.set('unexpected', 'true')
        next = await this.nextToken()
        if (next !== ',') break
        this.offset++
        next = await this.nextToken()
      }
      if (next !== '}') throw invalidBackup()
    }
    this.offset++
    if (fields === undefined) return 'null'
    const properties: string[] = []
    fields.forEach((value: string, key: string): void => { properties.push(JSON.stringify(key) + ':' + value) })
    return '{' + properties.join(',') + '}'
  }

  private async readArray(depth: number, attachments?: BackupAttachmentSink, field: string = ''): Promise<number> {
    this.offset++
    let count = 0
    if (await this.nextToken() !== ']') {
      for (;;) {
        if (attachments === undefined) await this.readValue(false, false, MetadataSection.Skip, depth + 1)
        else await attachments.write(field, await this.captureValue(depth + 1))
        count++
        const next = await this.nextToken()
        if (next === ']') break
        if (next !== ',') throw invalidBackup()
        this.offset++
      }
    }
    this.offset++
    return count
  }

  private async readValue(keep: boolean, keepString: boolean, section: MetadataSection, depth: number): Promise<string> {
    if (depth > MAX_JSON_DEPTH) throw invalidBackup()
    const char = await this.nextToken()
    if (char === '"') return this.readString(keepString)
    if (char === '{') {
      return this.readObject(section, depth)
    }
    if (char === '[') {
      await this.readArray(depth)
      return 'null'
    }
    const value = await this.readScalar()
    return keep ? value : 'null'
  }

  private async readScalar(): Promise<string> {
    let value = ''
    while (await this.fill()) {
      const start = this.offset
      while (this.offset < this.chunk.length && /[0-9a-zE+.\-]/.test(this.chunk[this.offset])) this.offset++
      if (value.length + this.offset - start > MAX_METADATA_TOKEN_LENGTH) throw invalidBackup()
      value += this.chunk.slice(start, this.offset)
      if (this.offset < this.chunk.length) break
    }
    if (!/^(?:null|true|false|-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?)$/.test(value)) throw invalidBackup()
    return value
  }

  private async readString(retain: boolean): Promise<string> {
    this.offset++
    let captured = '"'
    let escaped = false
    let unicodeDigits = 0
    while (await this.fill()) {
      const start = this.offset
      while (this.offset < this.chunk.length) {
        // Long Base64 and other plain runs contain no escapes. Advance by runs
        // while still validating every delimiter and any cross-block escape.
        if (!retain && !escaped && unicodeDigits === 0) {
          this.stringDelimiter.lastIndex = this.offset
          const delimiter = this.stringDelimiter.exec(this.chunk)
          if (delimiter === null) {
            this.offset = this.chunk.length
            break
          }
          this.offset = delimiter.index
        }
        const code = this.chunk.charCodeAt(this.offset++)
        if (unicodeDigits > 0) {
          if (!((code >= 48 && code <= 57) || (code >= 65 && code <= 70) || (code >= 97 && code <= 102))) {
            throw invalidBackup()
          }
          unicodeDigits--
        } else if (escaped) {
          escaped = false
          if (code === 117) unicodeDigits = 4
          else if (!'"\\/bfnrt'.includes(String.fromCharCode(code))) throw invalidBackup()
        } else if (code === 34) {
          return retain && captured.length + this.offset - start <= MAX_METADATA_TOKEN_LENGTH
            ? captured + this.chunk.slice(start, this.offset) : '""'
        } else if (code === 92) {
          escaped = true
        } else if (code < 32) {
          throw invalidBackup()
        }
      }
      if (retain && captured.length + this.offset - start <= MAX_METADATA_TOKEN_LENGTH) {
        captured += this.chunk.slice(start, this.offset)
      } else {
        retain = false
      }
    }
    throw invalidBackup()
  }
}
