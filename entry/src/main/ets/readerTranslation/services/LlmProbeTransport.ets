import { http } from '@kit.NetworkKit'

export interface ProbeResponse {
  statusCode: number
  body: string
}
export interface ProbeRequest {
  url: string
  headers: Record<string, string>
  body: string
  accountId?: string
}
export interface ProbeTransport {
  send(request: ProbeRequest): Promise<ProbeResponse>
}

// A key blur and an explicit check can start together. Share only the same
// in-flight account GET, never a cached result, anonymous control or model POST.
class ProbeRequestTask {
  readonly client: http.HttpRequest = http.createHttp()
  readonly response: Promise<ProbeResponse>
  settled: boolean = false
  readers: number = 0
  readonly request: ProbeRequest
  constructor(request: ProbeRequest) {
    this.request = request
    this.response = this.execute()
  }

  private async execute(): Promise<ProbeResponse> {
    const options: http.HttpRequestOptions = {
      method: this.request.body ? http.RequestMethod.POST : http.RequestMethod.GET,
      header: this.request.headers, expectDataType: http.HttpDataType.STRING, usingCache: false,
      connectTimeout: 8000, readTimeout: 20000, maxLimit: 2097152, maxRedirects: 0,
    }
    if (this.request.body) options.extraData = this.request.body
    try {
      const response = await this.client.request(this.request.url, options)
      return { statusCode: response.responseCode, body: typeof response.result === 'string' ? response.result : '' }
    } catch (_) {
      throw new Error('Connection check failed')
    } finally {
      this.settled = true
    }
  }
}

interface ProbeReader { task: ProbeRequestTask }

export class NetworkProbe implements ProbeTransport {
  private static pending: Set<ProbeRequestTask> = new Set<ProbeRequestTask>()
  private active: Set<ProbeReader> = new Set<ProbeReader>()

  cancel(): void {
    for (const reader of this.active) this.release(reader)
  }

  private release(reader: ProbeReader): void {
    if (!this.active.delete(reader)) return
    const entry = reader.task
    if (--entry.readers === 0) {
      NetworkProbe.pending.delete(entry)
      entry.client.destroy()
    }
  }

  async send(request: ProbeRequest): Promise<ProbeResponse> {
    const share = !!request.accountId && !request.body && !!request.headers['Authorization']
    let entry: ProbeRequestTask | undefined = undefined
    if (share) {
      for (const other of NetworkProbe.pending) {
        if (!other.settled && other.request.accountId === request.accountId && other.request.url === request.url &&
          other.request.headers['Authorization'] === request.headers['Authorization']) {
          entry = other
          break
        }
      }
    }
    if (!entry) {
      entry = new ProbeRequestTask(request)
      if (share) NetworkProbe.pending.add(entry)
    }
    const reader: ProbeReader = { task: entry }
    this.active.add(reader)
    entry.readers++
    try {
      return await entry.response
    } finally {
      this.release(reader)
    }
  }
}

export function probeHttpError(status: number): string {
  if (status === 200) return ''
  if (status === 401) return 'auth'
  if (status === 402) return 'balance'
  if (status === 403) return 'denied'
  if (status === 429) return 'rate'
  if (status === 404 || status === 405) return 'route'
  return status >= 500 ? 'server' : 'rejected'
}
