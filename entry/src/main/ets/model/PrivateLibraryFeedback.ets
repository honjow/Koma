import { AppStrings } from '../i18n/AppStrings'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'

// Keep informational text and successful results in the form's original alignment.
export function privateLibraryFormFailed(key: string): boolean {
  return key.endsWith('_failed') || key.includes('_error_') || key === 'server_status_key_unavailable'
}

// A proxy may return a login page, a private address or a token in an error.
// Both settings and browsing use only known reasons and numeric status codes.
function privateLibraryReasonKey(error: PrivateLibraryRequestError): string {
  const code = error.code
  if (error.kind === 'credentials') return 'server_hint_credentials'
  if (error.kind === 'response') return 'server_hint_response'
  if (error.kind === 'pagination') return 'server_hint_pagination'
  if (error.kind === 'network') {
    if (code === 2300028) return 'server_hint_timeout'
    if (code === 2300006 || code === 2300005) return 'server_hint_dns'
    if (code === 2300060 || code === 2300051 || code === 2300035) return 'server_hint_tls'
    if (code === 2300047) return 'server_hint_response'
    return 'server_hint_network'
  }
  if (code === 401) return 'server_hint_credentials'
  if (code === 403) return 'server_hint_forbidden'
  if (code === 404 || code === 405 || code === 501) return 'server_hint_endpoint'
  if (code === 408 || code === 504) return 'server_hint_timeout'
  if (code === 429) return 'server_hint_rate_limit'
  if (code >= 500) return 'server_hint_server'
  return 'server_hint_request'
}

export function privateLibraryFailureMessage(error: Error, provider: string): string {
  if (!(error instanceof PrivateLibraryRequestError)) return AppStrings.get('server_hint_unknown').replace('%s', provider)
  const reason = AppStrings.get(privateLibraryReasonKey(error)).replace('%s', provider)
  if (error.kind === 'http') return `HTTP ${error.code} · ${reason}`
  if (error.kind === 'network' && error.code > 0) return `${reason} (${error.code})`
  return reason
}

export function privateLibraryDiagnostic(error: Error): string {
  return error instanceof PrivateLibraryRequestError ? `${error.kind}_${error.code}` : 'unknown'
}
