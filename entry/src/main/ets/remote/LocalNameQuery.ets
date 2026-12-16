// RFC 6762 §5.1 / §6.7. Use a one-shot A query from an ephemeral port.
// It contains just the configured host. URLs, ports, credentials and the
// remainder of the DNS packet never leave the caller as discovery metadata.
export interface LocalNameAnswer {
  address: string
  lifetime: number
}

interface DnsName {
  value: string
  next: number
}

export function localHostOf(target: string): string {
  const match = /^https?:\/\/([^:\/?#@]+)(?::[0-9]+)?(?:[\/?#]|$)/i.exec(target)
  if (!match) return ''
  const host = match[1].toLowerCase().replace(/\.$/, '')
  if (host.length > 253 || !host.endsWith('.local')) return ''
  for (const label of host.split('.')) {
    if (!/^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(label)) return ''
  }
  return host
}

export function localNameQuestion(host: string, id: number): ArrayBuffer {
  const data: number[] = [(id >> 8) & 255, id & 255, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]
  for (const label of host.split('.')) {
    data.push(label.length)
    for (let i = 0; i < label.length; i++) data.push(label.charCodeAt(i))
  }
  data.push(0, 0, 1, 0, 1)
  return new Uint8Array(data).buffer as ArrayBuffer
}

function word(bytes: Uint8Array, start: number): number {
  return bytes[start] * 256 + bytes[start + 1]
}

function nameAt(bytes: Uint8Array, start: number): DnsName | undefined {
  let value = ''
  let pos = start
  let next = 0
  let hops = 0
  while (pos < bytes.length) {
    const n = bytes[pos++]
    if (n === 0) return { value: value.toLowerCase(), next: next || pos }
    if (n >= 192) {
      if (pos >= bytes.length || ++hops > 16) return undefined
      const pointer = (n & 63) * 256 + bytes[pos++]
      if (pointer < 12 || pointer >= pos - 2) return undefined
      if (next === 0) next = pos
      pos = pointer
      continue
    }
    if (n > 63 || pos + n > bytes.length) return undefined
    if (value.length) value += '.'
    if (value.length + n > 253) return undefined
    for (let i = 0; i < n; i++) {
      const c = bytes[pos++]
      if (c === 46 || c < 33 || c > 126) return undefined
      value += String.fromCharCode(c)
    }
  }
  return undefined
}

function ipv4(address: string): number {
  const values = address.split('.')
  if (values.length !== 4) return -1
  let number = 0
  for (const value of values) {
    if (!/^[0-9]{1,3}$/.test(value) || Number(value) > 255) return -1
    number = number * 256 + Number(value)
  }
  if (number < 0x01000000 || number >= 0xe0000000 || (number >>> 24) === 127) return -1
  return number
}

// Accept only the queried A record and only when the answering host is
// itself the address on our link. A gateway or unrelated additional record
// must not redirect a private-library login.
export function localNameAnswer(packet: ArrayBuffer, host: string, id: number, sender: string, port: number,
  local: string, prefix: number): LocalNameAnswer | undefined {
  if (port !== 5353 || packet.byteLength < 30 || packet.byteLength > 9000 || !Number.isInteger(prefix) ||
    prefix < 1 || prefix > 32) return undefined
  const src = ipv4(sender)
  const own = ipv4(local)
  if (src < 0 || own < 0 || (src >>> (32 - prefix)) !== (own >>> (32 - prefix))) return undefined
  const bytes = new Uint8Array(packet)
  if (word(bytes, 0) !== id || (word(bytes, 2) & 0xfa0f) !== 0x8000 || word(bytes, 4) !== 1) return undefined
  const answers = word(bytes, 6)
  if (answers < 1 || answers > 128) return undefined
  const question = nameAt(bytes, 12)
  if (!question || question.value !== host || question.next + 4 > bytes.length ||
    word(bytes, question.next) !== 1 || word(bytes, question.next + 2) !== 1) return undefined
  let offset = question.next + 4
  for (let i = 0; i < answers; i++) {
    const name = nameAt(bytes, offset)
    if (!name || name.next + 10 > bytes.length) return undefined
    const start = name.next
    const length = word(bytes, start + 8)
    offset = start + 10 + length
    if (offset > bytes.length) return undefined
    if (name.value !== host || word(bytes, start) !== 1 || (word(bytes, start + 2) & 32767) !== 1 || length !== 4) continue
    const ttl = word(bytes, start + 4) * 65536 + word(bytes, start + 6)
    if (ttl === 0 || word(bytes, start + 10) * 65536 + word(bytes, start + 12) !== src) continue
    return { address: sender, lifetime: Math.min(ttl, 10) * 1000 }
  }
  return undefined
}
