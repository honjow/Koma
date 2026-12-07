export function isActivePro(active: boolean, expiresAt: number, now: number = Date.now()): boolean {
  return active && (expiresAt === 0 || expiresAt > now)
}

export const PRO_BENEFIT_KEYS: string[] = [
  'membership_benefit_reader_enhancement',
  'membership_benefit_cover_enhancement',
  'membership_benefit_auto_update',
  'membership_benefit_private_libraries',
  'comic_translation_settings_title',
  'membership_benefit_app_icons',
  'settings_continuation_enabled_title',
  'settings_row_reader_smart_key_title',
  'backup_auto_cloud_title',
]
