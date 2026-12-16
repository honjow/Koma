import { socket, connection } from '@kit.NetworkKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { util } from '@kit.ArkTS'
import { LocalNameAnswer, localHostOf, localNameAnswer, localNameQuestion } from './LocalNameQuery'

interface LocalAddress {
  ip: string
  until: number
  network: number
}

const pending = new Map<string, Promise<LocalAddress | undefined>>()
const recent = new Map<string, LocalAddress>()

async function oneShot(host: string, link: connection.LinkAddress): Promise<LocalNameAnswer | undefined> {
  const channel = socket.constructUDPSocketInstance()
  const id = parseInt(util.generateRandomUUID().slice(0, 4), 16) || 1
  const address = link.address.address
  const query = localNameQuestion(host, id)
  let expired = -1
  let retry = -1
  let done = false
  const send = (): void => {
    if (!done) void channel.send({ data: query, address: { address: '224.0.0.251', port: 5353 } }).catch((): void => {})
  }
  try {
    return await new Promise<LocalNameAnswer | undefined>((resolve) => {
      expired = setTimeout((): void => { resolve(undefined) }, 1500)
      channel.on('message', (event: socket.SocketMessageInfo): void => {
        const reply = localNameAnswer(event.message, host, id, event.remoteInfo.address, event.remoteInfo.port,
          address, link.prefixLength)
        if (reply) resolve(reply)
      })
      channel.on('error', (): void => { resolve(undefined) })
      void channel.bind({ address, port: 0 }).then((): void => {
        if (done) return
        send()
        retry = setTimeout(send, 600)
      }).catch((): void => { resolve(undefined) })
    })
  } finally {
    done = true
    if (expired >= 0) clearTimeout(expired)
    if (retry >= 0) clearTimeout(retry)
    try { await channel.close() } catch (_error) {}
  }
}

async function lookup(host: string, network: connection.NetHandle): Promise<LocalAddress | undefined> {
  try {
    const caps = await connection.getNetCapabilities(network)
    if (!caps.bearerTypes.includes(connection.NetBearType.BEARER_WIFI) &&
      !caps.bearerTypes.includes(connection.NetBearType.BEARER_ETHERNET)) return undefined
    const properties = await connection.getConnectionProperties(network)
    const link = properties.linkAddresses.find((item: connection.LinkAddress): boolean =>
      item.prefixLength > 0 && item.prefixLength <= 32 && /^\d+\.\d+\.\d+\.\d+$/.test(item.address.address))
    if (!link) return undefined
    const answer = await oneShot(host, link)
    if (!answer || network.netId !== connection.getDefaultNetSync().netId) return undefined
    const record: LocalAddress = { ip: answer.address, until: Date.now() + answer.lifetime, network: network.netId }
    if (recent.size >= 8) recent.clear()
    recent.set(host, record)
    return record
  } catch (_error) {
    return undefined
  }
}

async function resolve(host: string): Promise<LocalAddress | undefined> {
  let network: connection.NetHandle
  try { network = await connection.getDefaultNet() } catch (_error) { return undefined }
  const key = network.netId + ':' + host
  const previous = pending.get(key)
  if (previous) return previous
  const job = lookup(host, network)
  pending.set(key, job)
  try { return await job } finally { pending.delete(key) }
}

function current(record: LocalAddress): boolean {
  try {
    return record.until > Date.now() && connection.getDefaultNetSync().netId === record.network
  } catch (_error) { return false }
}

// Suwayomi only. A name lookup failure precedes any HTTP bytes. Never retry a
// POST after an ambiguous timeout, proxy failure, HTTP error or TLS failure.
// The caller keeps the complete original URL and uses RCP's request-local
// DNS rule. No global DNS entry or numeric server address is persisted.
export async function withLocalNameFallback<T>(target: string, ordinary: () => Promise<T>,
  pinned: (ip: string) => Promise<T>): Promise<T> {
  const host = localHostOf(target)
  if (!host) return ordinary()
  let record = recent.get(host)
  if (!record || !current(record)) {
    recent.delete(host)
    try {
      return await ordinary()
    } catch (error) {
      if ((error as BusinessError).code !== 2300006) throw error as Error
      try { record = await resolve(host) } catch (_error) {}
      if (!record || !current(record)) throw error as Error
    }
  }
  try {
    return await pinned(record.ip)
  } catch (error) {
    if (recent.get(host) === record) recent.delete(host)
    throw error as Error
  }
}
