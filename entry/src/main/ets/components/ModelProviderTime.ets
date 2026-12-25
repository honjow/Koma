import { appDateTime, appTime } from '../i18n/AppDateTime'
import { AppStrings } from '../i18n/AppStrings'

export function quotaResetText(reset: number, now: number): string {
  const ms = reset - now
  if (!Number.isFinite(ms) || ms <= 0) return AppStrings.get('llm_quota_due')
  if (ms < 60000) return AppStrings.get('llm_quota_soon')
  const minutes = Math.ceil(ms / 60000)
  const hours = Math.floor(minutes / 60)
  const days = Math.floor(hours / 24)
  const parts: string[] = []
  if (days) parts.push(AppStrings.format('llm_quota_days', days))
  if (hours % 24) parts.push(AppStrings.format('llm_quota_hours', hours % 24))
  if (!days && minutes % 60) parts.push(AppStrings.format('llm_quota_minutes', minutes % 60))
  return AppStrings.format('llm_quota_reset', parts.join(' '))
}

export function normalizeQuotaErrorCode(reason: string): string {
  if (reason === 'auth' || reason === 'rate' || reason === 'denied') return reason
  return reason ? 'unavailable' : ''
}

export function quotaErrorFullKey(code: string): string {
  if (code === 'auth' || code === 'rate' || code === 'denied') return 'llm_check_' + code
  return 'llm_quota_unavailable'
}

export function quotaCachedErrorPrefix(code: string): string {
  const shortKey = code === 'auth' || code === 'rate' || code === 'denied'
    ? 'llm_quota_error_' + code
    : 'llm_quota_error_unavailable'
  return AppStrings.format('llm_quota_cached_error_prefix', AppStrings.get(shortKey))
}

function sameLocalDay(a: number, b: number): boolean {
  const left = new Date(a)
  const right = new Date(b)
  return left.getFullYear() === right.getFullYear() &&
    left.getMonth() === right.getMonth() &&
    left.getDate() === right.getDate()
}

export function quotaTimestampText(at: number, now: number,
  locale: string = AppStrings.effectiveLocale()): string {
  return sameLocalDay(at, now) ? appTime(at, locale) : appDateTime(at, false, locale)
}
