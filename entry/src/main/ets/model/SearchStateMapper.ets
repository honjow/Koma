import { AppStrings } from '../i18n/AppStrings'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { privateLibraryDiagnostic, privateLibraryFailureMessage } from './PrivateLibraryFeedback'
import { SourceRuntimeError } from './SourceRuntimeError'

export type CrossSearchSectionState = 'pending' | 'running' | 'empty' | 'timeout' | 'failed' | 'unsupported' | 'ready'

export interface SearchDiagnostic {
  code: string
  userText: string
}

export function searchStateUserText(state: CrossSearchSectionState, diagnosticCode: string = ''): string {
  if (state === 'pending') {
    return AppStrings.get('search_state_pending')
  }
  if (state === 'running') {
    return AppStrings.get('search_state_running')
  }
  if (state === 'empty') {
    return AppStrings.get('search_state_empty')
  }
  if (state === 'timeout') {
    return AppStrings.get('search_state_timeout')
  }
  if (state === 'unsupported') {
    return diagnosticCode === 'not_configured'
      ? AppStrings.get('search_state_not_configured')
      : AppStrings.get('search_state_unsupported')
  }
  if (state === 'failed') {
    // Diagnostic codes belong to logs; ordinary search failures use localized text.
    return AppStrings.get('search_state_failed')
  }
  return ''
}

export function safeDiagnosticCode(value: string): string {
  const normalized = value.trim().toLocaleLowerCase()
  if (normalized.length === 0) {
    return 'unknown'
  }
  let safe = ''
  for (let index = 0; index < normalized.length; index += 1) {
    const ch = normalized.charAt(index)
    if ((ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch === '_' || ch === '-') {
      safe += ch
    }
  }
  return safe.length === 0 ? 'unknown' : safe.substring(0, 48)
}

export function safeSearchDiagnostic(error: Error, provider: string = ''): SearchDiagnostic {
  if (provider && error instanceof PrivateLibraryRequestError) {
    const timeout = error.kind === 'network' && error.code === 2300028 ||
      error.kind === 'http' && (error.code === 408 || error.code === 504)
    return { code: timeout ? 'timeout' : privateLibraryDiagnostic(error as Error),
      userText: privateLibraryFailureMessage(error as Error, provider) }
  }
  if (provider === 'WebDAV') {
    if (error.message === 'remote_server_changed') {
      return { code: 'remote_server_changed', userText: AppStrings.get('remote_history_server_mismatch') }
    }
    if (error.message === 'webdav_image_missing') {
      return { code: 'webdav_image_missing', userText: AppStrings.get('server_missing_work') }
    }
    if (error.message === 'webdav_config_required') {
      return { code: 'webdav_config_required', userText: AppStrings.get('search_webdav_config_required') }
    }
  }
  if (error instanceof SourceRuntimeError) {
    const details = error.diagnostic
    return { code: details.code !== 'unknown' ? details.code : details.reason,
      userText: error.userTextFor(searchStateUserText('failed')) }
  }
  const message = error.message.toLocaleLowerCase()
  let code = 'search_failed'
  if (message.indexOf('timeout') >= 0 || message.indexOf('timed out') >= 0 || message.indexOf('超时') >= 0) {
    code = 'timeout'
  } else if (message.indexOf('network') >= 0 || message.indexOf('http') >= 0 || message.indexOf('fetch') >= 0) {
    code = 'network_error'
  } else if (message.indexOf('source') >= 0 || message.indexOf('源') >= 0 || message.indexOf('wasm') >= 0 || message.indexOf('runtime') >= 0) {
    code = 'source_runtime'
  }
  return {
    code,
    userText: searchStateUserText(code === 'timeout' ? 'timeout' : 'failed', code),
  }
}
