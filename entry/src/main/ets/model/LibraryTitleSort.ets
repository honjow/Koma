import { i18n, intl } from '@kit.LocalizationKit'

/** One collator per sort keeps the current locale and compares digit runs by value. */
export function libraryTitleCollator(): intl.Collator {
  return new intl.Collator(i18n.System.getSystemLocale(), { numeric: true })
}
