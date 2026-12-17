import { i18n } from '@kit.LocalizationKit'
import { AppStrings } from '../i18n/AppStrings'

// Language autonyms, shared by source browsing and package management.
// Only presentation is normalized; package/index identifiers stay untouched.
const names: Map<string, string> = new Map()

export function sourceLanguageName(language: string, displayLocale: string = ''): string {
  const code = language.trim()
  if (code.length === 0) return ''
  // The source declaration "all" is a multilingual catalogue, not a language-filter master switch.
  if (code.toLowerCase() === 'all') return AppStrings.get('source_catalog_language_multilingual')
  // Browsing keeps autonyms. A confirmation can instead request the
  // interface language without changing any later group headings.
  const key = displayLocale ? displayLocale + ':' + code : code
  const cached = names.get(key)
  if (cached !== undefined) return cached
  const tag = code.replace(/_/g, '-')
  const normalized = tag.toLowerCase() === 'zh-cn' ? 'zh-Hans' :
    tag.toLowerCase() === 'zh-tw' ? 'zh-Hant' : tag
  let label = code
  try {
    label = i18n.System.getDisplayLanguage(normalized, displayLocale || normalized, true) || code
  } catch (_error) {
    // Unknown/custom codes retain the declaration rather than inventing a language.
  }
  names.set(key, label)
  return label
}
