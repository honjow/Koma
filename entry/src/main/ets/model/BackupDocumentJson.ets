/** Parse each field and array entry independently. Ark's whole-document parser can
 * exhaust the shared heap on backups that carry many source packages or covers. */
export async function parseBackupDocumentJson(json: string | BackupJsonStringChunks, yieldOnUi: boolean = true,
  keepPreviewStringsInChunks: boolean = false): Promise<Record<string, Object>> {
  const input = typeof json === 'string' ? new BackupJsonStringChunks([json]) : json
  return await new BackupDocumentJsonReader(input, yieldOnUi, keepPreviewStringsInChunks).read()
}

const BACKUP_JSON_STRING_CHUNK: number = 64 * 1024
const BACKUP_JSON_YIELD_INTERVAL: number = 4 * BACKUP_JSON_STRING_CHUNK

/** Nested library and progress JSON stays segmented. Reading a joined Ark string
 * can flatten it into another full-size shared heap allocation. */
export class BackupJsonStringChunks {
  readonly length: number
  private readonly parts: string[]
  private readonly starts: number[] = []
  private current: number = 0

  constructor(parts: string[]) {
    this.parts = parts
    let length = 0
    parts.forEach((part: string): void => {
      this.starts.push(length)
      length += part.length
    })
    this.length = length
  }

  charAt(offset: number): string {
    return offset >= this.length ? '' : String.fromCharCode(this.charCodeAt(offset))
  }

  charCodeAt(offset: number): number {
    if (offset >= this.length) return Number.NaN
    const index = this.partIndex(offset)
    return this.parts[index].charCodeAt(offset - this.starts[index])
  }

  slice(start: number, end: number): string {
    if (start >= end) return ''
    let index = this.partIndex(start)
    const firstBase = this.starts[index]
    const firstPart = this.parts[index]
    if (end <= firstBase + firstPart.length) return firstPart.slice(start - firstBase, end - firstBase)
    const chunks: string[] = []
    while (start < end) {
      const base = this.starts[index]
      const part = this.parts[index++]
      const limit = Math.min(end, base + part.length)
      chunks.push(part.slice(start - base, limit - base))
      start = limit
    }
    return chunks.join('')
  }

  private partIndex(offset: number): number {
    while (this.current > 0 && this.starts[this.current] > offset) this.current--
    while (this.current + 1 < this.parts.length && this.starts[this.current + 1] <= offset) this.current++
    return this.current
  }
}

class BackupDocumentJsonReader {
  private readonly json: BackupJsonStringChunks
  private readonly keepPreviewStringsInChunks: boolean
  private offset: number = 0
  private nextYield: number

  constructor(json: BackupJsonStringChunks, yieldOnUi: boolean, keepPreviewStringsInChunks: boolean) {
    this.json = json
    this.nextYield = yieldOnUi ? BACKUP_JSON_YIELD_INTERVAL : Number.POSITIVE_INFINITY
    this.keepPreviewStringsInChunks = keepPreviewStringsInChunks
  }

  async read(): Promise<Record<string, Object>> {
    const document: Record<string, Object> = {}
    this.expect('{')
    if (this.peek() !== '}') {
      do {
        if (this.peek() !== '"') throw new Error('backup_content_invalid')
        const start = this.offset
        this.skipString()
        const key = JSON.parse(this.json.slice(start, this.offset)) as string
        this.expect(':')
        const keepChunks = this.keepPreviewStringsInChunks && (key === 'libraryStore' || key === 'readingProgress')
        const value = this.peek() === '[' ? await this.readArray() : await this.readValue(keepChunks)
        if (key !== '__proto__') document[key] = value
        if (this.offset >= this.nextYield) await this.yieldToUi()
      } while (this.take(','))
    }
    this.expect('}')
    if (this.peek() !== '') throw new Error('backup_content_invalid')
    return document
  }

  private async readArray(): Promise<Object[]> {
    const values: Object[] = []
    this.expect('[')
    if (this.peek() !== ']') {
      do {
        values.push(await this.readValue())
        if (this.offset >= this.nextYield) await this.yieldToUi()
      } while (this.take(','))
    }
    this.expect(']')
    return values
  }

  private async readValue(keepChunks: boolean = false): Promise<Object> {
    const first = this.peek()
    const start = this.offset
    if (first === '"') {
      return await this.readString(keepChunks)
    } else if (first === '{' || first === '[') {
      let depth = 0
      do {
        if (this.offset >= this.json.length) throw new Error('backup_content_invalid')
        const code = this.json.charCodeAt(this.offset)
        if (code === 34) {
          this.skipString()
          continue
        }
        if (code === 123 || code === 91) depth++
        if (code === 125 || code === 93) depth--
        this.offset++
      } while (depth > 0)
    } else {
      while (this.offset < this.json.length && !',]}'.includes(this.json.charAt(this.offset))) {
        this.offset++
      }
    }
    // The native parser still validates the complete value and handles its escaping.
    return JSON.parse(this.json.slice(start, this.offset)) as Object
  }

  private async readString(keepChunks: boolean): Promise<string | BackupJsonStringChunks> {
    this.offset++
    let start = this.offset
    const parts: string[] = []
    while (this.offset < this.json.length) {
      const code = this.json.charCodeAt(this.offset++)
      if (code === 34) {
        parts.push(this.decodeStringPart(start, this.offset - 1))
        return keepChunks ? new BackupJsonStringChunks(parts) : parts.join('')
      }
      if (code === 92) {
        // Decode complete escape sequences, including Unicode escapes, within one chunk.
        this.offset += this.json.charCodeAt(this.offset) === 117 ? 5 : 1
      } else if (code >= 0xd800 && code <= 0xdbff && this.json.charCodeAt(this.offset) >= 0xdc00 &&
        this.json.charCodeAt(this.offset) <= 0xdfff) {
        this.offset++
      }
      if (this.offset - start >= BACKUP_JSON_STRING_CHUNK) {
        parts.push(this.decodeStringPart(start, this.offset))
        start = this.offset
        if (this.offset >= this.nextYield) await this.yieldToUi()
      }
    }
    throw new Error('backup_content_invalid')
  }

  private decodeStringPart(start: number, end: number): string {
    return JSON.parse('"' + this.json.slice(start, end) + '"') as string
  }

  private async yieldToUi(): Promise<void> {
    this.nextYield = this.offset + BACKUP_JSON_YIELD_INTERVAL
    await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 0) })
  }

  private skipString(): void {
    this.offset++
    while (this.offset < this.json.length) {
      const code = this.json.charCodeAt(this.offset++)
      if (code === 34) return
      if (code === 92) this.offset++
    }
    throw new Error('backup_content_invalid')
  }

  private peek(): string {
    while (this.offset < this.json.length) {
      const code = this.json.charCodeAt(this.offset)
      if (code !== 32 && code !== 9 && code !== 10 && code !== 13) break
      this.offset++
    }
    return this.json.charAt(this.offset)
  }

  private take(character: string): boolean {
    if (this.peek() !== character) return false
    this.offset++
    return true
  }

  private expect(character: string): void {
    if (!this.take(character)) throw new Error('backup_content_invalid')
  }
}
