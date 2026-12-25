import { i18n } from '@kit.LocalizationKit'
import { AppStrings } from './AppStrings'

// App language chooses the date order and day-period words. The device's
// explicit clock setting wins over that language's default hour cycle.
export function appDateTime(at: number, seconds: boolean = false,
  locale: string = AppStrings.effectiveLocale()): string {
  return new Intl.DateTimeFormat(locale || undefined, {
    year: 'numeric', month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit',
    second: seconds ? '2-digit' : undefined, hour12: !i18n.System.is24HourClock(),
  }).format(new Date(at))
}

export function appTime(at: number, locale: string = AppStrings.effectiveLocale()): string {
  return new Intl.DateTimeFormat(locale || undefined, {
    hour: '2-digit', minute: '2-digit', hour12: !i18n.System.is24HourClock(),
  }).format(new Date(at))
}
