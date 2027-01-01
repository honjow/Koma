import { sameSetting } from './SourceSettingsV2'
import type { SettingsFieldDescriptor } from '../model/SettingsFormFields'
import { sha256Hex } from '../Sha256'
import { util } from '@kit.ArkTS'
import { SourceSettingsRecord } from './SourceSettingsStore'

/** A page plan belongs to the exact source preference snapshot that produced it.
 * Keep empty legacy settings compatible without refreshing every cached book.
 * Persist only a digest, never another copy of settings or credentials.
 */
export function sourceSettingsFingerprint(values: SourceSettingsRecord): string {
  const keys = Object.keys(values).sort()
  if (keys.length === 0) return ''
  const entries: Object[] = keys.map((key: string): Object => [key, values[key]])
  try {
    return sha256Hex(new util.TextEncoder().encodeInto(JSON.stringify(entries)))
  } catch (error) {
    console.warn('[Source] settings_digest_failed')
    throw error as Error
  }
}

/** A prepared page plan is owned by the exact source package installation as
 * well as the preference snapshot. Updating the package can change page URLs,
 * expiring tickets and request headers, so settings alone cannot validate it. */
export function sourcePagePlanFingerprint(values: SourceSettingsRecord, packageIdentity: string): string {
  const settings = sourceSettingsFingerprint(values)
  try {
    return sha256Hex(new util.TextEncoder().encodeInto(packageIdentity + '\n' + settings))
  } catch (error) {
    console.warn('[Source] page_plan_digest_failed')
    throw error as Error
  }
}

/** Compare ordered raw values. Display labels, suggestions and language are not edits. */
export function sourceFieldChanged(field: SettingsFieldDescriptor, initial: SourceSettingsRecord,
  draft: SourceSettingsRecord): boolean {
  return !sameSetting(initial[field.id], draft[field.id])
}
