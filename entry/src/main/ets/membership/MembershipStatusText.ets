import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState } from '../state/LanguageState'

export function membershipStatusText(active: boolean, expiresAt: number): string {
  if (!active) return AppStrings.get('membership_inactive')
  if (expiresAt === 0) return AppStrings.get('membership_lifetime_active')
  if (expiresAt <= 0) return AppStrings.get('membership_active')
  const locale = connectLanguageState().effectiveLocale || undefined
  const date = new Intl.DateTimeFormat(locale, { year: 'numeric', month: 'long', day: 'numeric' })
  return AppStrings.format('membership_valid_until', date.format(new Date(expiresAt)))
}
