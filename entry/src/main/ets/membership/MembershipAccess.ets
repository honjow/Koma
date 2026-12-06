export function isActivePro(active: boolean, expiresAt: number, now: number = Date.now()): boolean {
  return active && (expiresAt === 0 || expiresAt > now)
}

export const PRO_BENEFIT_KEYS: string[] = [
  'membership_benefit_reader_enhancement',
  'membership_benefit_cover_enhancement',
  'membership_benefit_auto_update',
  'membership_benefit_private_libraries',
  'settings_continuation_enabled_title',
  'settings_row_reader_smart_key_title',
]
