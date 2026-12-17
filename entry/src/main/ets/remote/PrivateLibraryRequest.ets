export type PrivateLibraryErrorKind = 'http' | 'network' | 'credentials' | 'response' | 'pagination' |
  'source_missing' | 'source_unavailable' | 'source_failed' | 'server_operation' | 'chapter_pages'

// Only stable reason codes cross the transport boundary. The body and URL can contain secrets.
export class PrivateLibraryRequestError extends Error {
  readonly kind: PrivateLibraryErrorKind
  readonly code: number

  constructor(kind: PrivateLibraryErrorKind, code: number = 0) {
    super(`private_library_${kind}_${code}`)
    this.kind = kind
    this.code = code
  }

  static isAccessDenied(error: Error): boolean {
    return error instanceof PrivateLibraryRequestError && (error.kind === 'credentials' ||
      error.kind === 'http' && (error.code === 401 || error.code === 403))
  }
}

// Called only for a Suwayomi page after the existing transport retries.
// An image 404 says nothing about the configured GraphQL endpoint.
export function suwayomiPageFailure(error: Error): Error {
  const http = /^reader_remote_image_http_(\d{3})$/.exec(error.message)
  if (http) return new PrivateLibraryRequestError(http[1] === '404' ? 'chapter_pages' : 'http', Number(http[1]))
  const failed = /^reader_remote_image_fetch_failed_(\d+|unknown)$/.exec(error.message)
  if (failed) return new PrivateLibraryRequestError('network', Number(failed[1]) || 0)
  return error
}

// The private library form accepts a LAN IPv4 address with an optional port and base path.
// Expand it only for transport and URL matching. The saved string still owns
// credentials, previous comic IDs and reading history. Never downgrade HTTPS.
export function privateLibraryHttpUrl(value: string): string {
  return /^(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5})?(?:\/|$)/.test(value) ? 'http://' + value : value
}

export function privateLibraryOrigin(uri: string): string {
  const match = /^(https?):\/\/(\[[^\]]+\]|[^@:/?#\\\s]+)(?::([0-9]+))?(?:[/?#]|$)/i.exec(privateLibraryHttpUrl(uri.trim()))
  if (match === null) {
    return ''
  }
  // Origin comparisons must not vary with the system's display language.
  const scheme = match[1].toLowerCase()
  const host = match[2].toLowerCase()
  if (host.length === 0) {
    return ''
  }
  const specifiedPort = match[3] ?? ''
  const effectivePort = specifiedPort.length > 0
    ? specifiedPort
    : (scheme === 'https' ? '443' : '80')
  return `${scheme}://${host}:${effectivePort}`
}
