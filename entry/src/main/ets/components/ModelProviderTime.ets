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
