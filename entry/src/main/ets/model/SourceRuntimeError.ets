import { AppStrings } from '../i18n/AppStrings'
import { SourceRuntimeCallResponse } from '../sourceRuntime/NativeSourceRuntime'
import { sourceRuntimeChallengeStatus } from '../sourceRuntime/SourceRuntimeOperationGuard'

export interface SourceFailureDetails {
  reason: string
  code: string
  status: number
  kind: string
}

const SOURCE_FAILURE_CODES: string[] = [
  'timeout', 'network_error', 'http_error', 'region_restricted', 'permission_denied', 'challenge_required', 'auth_required',
  'unauthorized', 'forbidden', 'paid_chapter', 'chapter_locked', 'chapter_unavailable',
  'rate_limited', 'rate_limit', 'image_quota_exhausted', 'not_found', 'content_removed', 'no_chapters', 'server_error', 'client_error', 'parse_error',
  'invalid_response', 'invalid_json', 'malformed_result', 'result_too_large', 'request_too_large',
  'source_disabled', 'source_changed', 'source_id_not_registered', 'wasm_missing', 'unsupported', 'host_feature_required',
  'source_manifest_unavailable',
  'unsupported_operation', 'not_implemented', 'not_supported', 'wamr_runtime_error', 'runtime_error', 'source_worker_failed',
  'wasm_load_failed', 'wasm_instantiate_failed', 'wasm_environment_failed', 'missing_export',
  'wasm_call_failed', 'source_init_failed',
]

function knownCode(raw: Object | string | number | boolean | null | undefined): string {
  if (typeof raw !== 'string') return 'unknown'
  const code = raw.trim().toLowerCase()
  return SOURCE_FAILURE_CODES.includes(code) ? code : 'unknown'
}

export function sourceFailureDetails(response: SourceRuntimeCallResponse, operationGuardId?: string): SourceFailureDetails {
  const reason = knownCode(response.reasonCode)
  const code = knownCode(response.error?.['code'])
  const candidates = [code, reason]
  let status = 0
  const statusValue = response.error?.['status'] ?? response.error?.['statusCode'] ?? response.error?.['responseCode']
  if (typeof statusValue === 'number' && Number.isInteger(statusValue) && statusValue >= 400 && statusValue <= 599) {
    status = statusValue
  }
  if (status === 0) {
    const message = response.error?.['message']
    if (typeof message === 'string') {
      const match = /\b(?:HTTP(?:\s+status)?|status(?:Code)?|responseCode)\s*[:=]?\s*([45][0-9]{2})\b/i.exec(message)
      if (match !== null) status = Number(match[1])
    }
  }
  let kind = 'runtime'
  if (candidates.includes('challenge_required')) kind = 'challenge'
  else if ((status === 0 || status === 402 || status === 403 || status === 429) &&
    candidates.includes('image_quota_exhausted')) kind = 'image_quota_exhausted'
  else if (status === 401 || candidates.some((item: string): boolean =>
    ['auth_required', 'unauthorized'].includes(item))) kind = 'auth'
  else if (status === 403 || candidates.some((item: string): boolean =>
    ['permission_denied', 'forbidden'].includes(item))) kind = 'access'
  else if (status === 429 || candidates.some((item: string): boolean => ['rate_limited', 'rate_limit'].includes(item))) kind = 'rate_limit'
  // A missing response may mean removal or a stale URL, not a confirmed takedown.
  // Never infer it from empty/invalid results, transport errors, or challenge text.
  else if ((status === 0 || status === 404) && candidates.includes('content_removed')) kind = 'content_removed'
  else if (status === 404 || candidates.includes('not_found')) kind = 'not_found'
  else if (status >= 500 || candidates.includes('server_error')) kind = 'server'
  // Chapter access states come only from explicit provider outcomes. Never
  // infer payment/login from an arbitrary error message, missing flags or 403.
  else if (status === 0 && candidates.includes('paid_chapter')) kind = 'paid_chapter'
  else if (status === 0 && candidates.includes('chapter_locked')) kind = 'chapter_locked'
  else if (status === 0 && candidates.includes('chapter_unavailable')) kind = 'chapter_unavailable'
  else if ((status === 0 || status === 400) && candidates.includes('region_restricted')) kind = 'region'
  else if (candidates.includes('timeout')) kind = 'timeout'
  else if (candidates.includes('network_error')) kind = 'network'
  else if (candidates.some((item: string): boolean =>
    ['parse_error', 'invalid_response', 'invalid_json', 'malformed_result'].includes(item))) kind = 'parse'
  else if (candidates.some((item: string): boolean => ['request_too_large', 'result_too_large'].includes(item))) kind = 'capacity'
  // Only an explicit provider outcome can identify a known empty catalogue.
  // A parse failure or a missing container must keep its original failure.
  else if (status === 0 && candidates.includes('no_chapters')) kind = 'no_chapters'
  else if (candidates.some((item: string): boolean =>
    ['source_disabled', 'source_id_not_registered', 'wasm_missing'].includes(item))) kind = 'unavailable'
  else if (status === 0 && candidates.includes('host_feature_required')) kind = 'host_feature_required'
  else if (status === 0 && candidates.includes('source_manifest_unavailable')) kind = 'manifest_unavailable'
  else if (candidates.some((item: string): boolean => ['unsupported', 'unsupported_operation', 'not_implemented', 'not_supported'].includes(item))) kind = 'unsupported'
  else if (candidates.includes('wasm_load_failed') || candidates.includes('missing_export')) kind = 'load'
  else if (candidates.some((item: string): boolean =>
    ['wasm_instantiate_failed', 'wasm_environment_failed', 'source_init_failed'].includes(item))) kind = 'init'
  else if (candidates.includes('wasm_call_failed')) kind = 'execute'
  const confirmedChallenge = operationGuardId === undefined ? 0 : sourceRuntimeChallengeStatus(operationGuardId)
  if (confirmedChallenge >= 400 && (status === 0 || status === confirmedChallenge) &&
    ['runtime', 'parse', 'access', 'auth', 'server'].includes(kind)) {
    return { reason, code: 'challenge_required', status: confirmedChallenge, kind: 'challenge' }
  }
  return { reason, code, status, kind }
}

export function sourceFailureText(details: SourceFailureDetails, fallback: string = AppStrings.get('source_failure_runtime')): string {
  // Keep internal failures in diagnostics. The caller knows which action failed.
  if (['runtime', 'load', 'init', 'execute', 'parse', 'capacity'].includes(details.kind)) return fallback
  const text = AppStrings.get('source_failure_' + details.kind)
  if (details.kind === 'image_quota_exhausted') return text + '\n' + AppStrings.get('source_failure_image_quota_hint')
  return details.status > 0 ? AppStrings.format('source_failure_http', text, details.status) : text
}

export class SourceRuntimeError extends Error {
  readonly diagnostic: SourceFailureDetails
  readonly userText: string
  readonly challengeRequestId: string | undefined
  readonly interactionState: string | undefined

  constructor(response: SourceRuntimeCallResponse, operationGuardId?: string) {
    const diagnostic = sourceFailureDetails(response, operationGuardId)
    const userText = sourceFailureText(diagnostic)
    super(userText)
    this.name = 'SourceRuntimeError'
    this.diagnostic = diagnostic
    this.userText = userText
    const challengeRequestId = response.error?.['challengeRequestId']
    this.challengeRequestId = typeof challengeRequestId === 'string' && challengeRequestId.length <= 64 ? challengeRequestId : undefined
    const state = response.error?.['interactionState']
    this.interactionState = typeof state === 'string' && /^[A-Za-z0-9_.:-]{1,128}$/.test(state) ? state : undefined
  }

  userTextFor(fallback: string): string {
    return sourceFailureText(this.diagnostic, fallback)
  }
}
