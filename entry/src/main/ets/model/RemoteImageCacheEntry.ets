@Sendable
export class RemoteImageCacheEntry {
  readonly key: string
  readonly url: string
  readonly path: string
  readonly size: number
  lastAccessAt: number
  readonly avif: boolean | undefined

  constructor(key: string, url: string, path: string, size: number, lastAccessAt: number, avif: boolean | undefined) {
    this.key = key
    this.url = url
    this.path = path
    this.size = size
    this.lastAccessAt = lastAccessAt
    this.avif = avif
  }
}
