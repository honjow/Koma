import { buffer } from '@kit.ArkTS'

// Mihon backups and extension stores both carry signed 64-bit source IDs.
// Keep the original bits through the wire read, before any JS number conversion.
export class MihonProtoReader {
  private readonly bytes: Uint8Array
  private position: number = 0
  private wire: number = 0

  constructor(bytes: Uint8Array) {
    this.bytes = bytes
  }

  hasNext(): boolean {
    return this.position < this.bytes.length
  }

  private varint(): bigint {
    let value = 0n
    for (let i = 0; i < 10 && this.hasNext(); i++) {
      const byte = this.bytes[this.position++]
      if (i === 9 && byte > 1) break
      value |= BigInt(byte & 127) << BigInt(i * 7)
      if (byte < 128) return value
    }
    throw new Error('mihon_backup_invalid_varint')
  }

  private take(length: number): Uint8Array {
    if (length > this.bytes.length - this.position) throw new Error('mihon_backup_truncated')
    const start = this.position
    this.position += length
    return this.bytes.subarray(start, this.position)
  }

  private requireWire(wire: number): void {
    if (this.wire !== wire) throw new Error('mihon_backup_invalid_field')
  }

  field(): number {
    const key = Number(this.varint())
    if (key < 8 || key > 0xffffffff) throw new Error('mihon_backup_invalid_field')
    this.wire = key & 7
    return key >>> 3
  }

  private int64(): bigint {
    this.requireWire(0)
    return BigInt.asIntN(64, this.varint())
  }

  integer(): number {
    const value = Number(this.int64())
    if (!Number.isSafeInteger(value)) throw new Error('mihon_backup_number_overflow')
    return value
  }

  id(): string {
    return this.int64().toString()
  }

  ids(): string[] {
    if (this.wire === 0) return [this.id()]
    const packed = this.message()
    const values: string[] = []
    while (packed.hasNext()) values.push(packed.id())
    return values
  }

  private delimited(): Uint8Array {
    this.requireWire(2)
    return this.take(Number(this.varint()))
  }

  /** @throws 数据截断或文本解码失败时向记录解析器传播。 */
  string(): string {
    const data = this.delimited()
    if (data.byteLength === 0) return ''
    return buffer.from(data.buffer, data.byteOffset, data.byteLength).toString('utf-8')
  }

  message(): MihonProtoReader {
    return new MihonProtoReader(this.delimited())
  }

  float(): number {
    this.requireWire(5)
    const data = this.take(4)
    return new DataView(data.buffer, data.byteOffset, data.byteLength).getFloat32(0, true)
  }

  skip(): void {
    switch (this.wire) {
      case 0: this.varint(); break
      case 1: this.take(8); break
      case 2: this.delimited(); break
      case 5: this.take(4); break
      default: throw new Error('mihon_backup_invalid_field')
    }
  }
}
