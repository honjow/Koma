import { AppStrings } from '../i18n/AppStrings'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'

// Both entry points stop on the first interrupted book. Only that book can
// have a newly queued journal entry. A failed shelf refresh after the batch
// must not turn unattempted books into pending writes.
export class ServerReadBatch {
  private completed: number = 0
  private pending: boolean = false
  private readonly total: number

  constructor(total: number) { this.total = total }

  async track(save: Promise<number>): Promise<number> {
    try {
      const count = await save
      this.completed++
      return count
    } catch (error) {
      this.pending = (error as Error).message === 'suwayomi_sync_pending'
      throw error as Error
    }
  }

  failure(): string {
    if (this.completed === this.total) return AppStrings.get('suwayomi_marks_refresh_failed')
    if (this.pending && this.total === 1) return AppStrings.get('suwayomi_sync_pending')
    if (this.pending) return AppStrings.format('suwayomi_marks_pending', String(this.completed),
      String(this.total - this.completed - 1))
    return AppStrings.format('suwayomi_marks_interrupted', String(this.completed), String(this.total))
  }
}

// Keep informational text and successful results in the form's original alignment.
export function privateLibraryFormFailed(key: string): boolean {
  return key.endsWith('_failed') || key.includes('_error_') || key === 'server_status_key_unavailable'
}

// A proxy may return a login page, a private address or a token in an error.
// Both settings and browsing use only known reasons and numeric status codes.
export function privateLibraryReasonKey(error: PrivateLibraryRequestError): string {
  const code = error.code
  if (error.kind === 'credentials') return 'server_hint_credentials'
  if (error.kind === 'response') return 'server_hint_response'
  if (error.kind === 'pagination') return 'server_hint_pagination'
  if (error.kind === 'source_missing') return 'suwayomi_source_missing'
  if (error.kind === 'source_unavailable') return 'suwayomi_source_unavailable'
  if (error.kind === 'source_failed') return 'suwayomi_source_failed'
  if (error.kind === 'server_operation') return 'suwayomi_server_operation_failed'
  if (error.kind === 'chapter_pages') return 'suwayomi_chapter_pages_failed'
  if (error.kind === 'network') {
    if (code === 2300028) return 'server_hint_timeout'
    if (code === 2300006 || code === 2300005) return 'server_hint_dns'
    if (code === 2300016 || code === 1007900016) return 'server_hint_http2'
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

// Preflight failed, the command was explicitly refused, or its receipt
// could not be confirmed. All three download entries share this distinction.
export function suwayomiDownloadFailureMessage(error: Error): string {
  if (error instanceof PrivateLibraryRequestError) return privateLibraryFailureMessage(error as Error, 'Suwayomi')
  if (error.message === 'download_not_removed') return AppStrings.get('suwayomi_download_not_removed')
  return AppStrings.get(error.message === 'queue_incomplete' ? 'suwayomi_queue_incomplete' : 'suwayomi_change_failed')
}
