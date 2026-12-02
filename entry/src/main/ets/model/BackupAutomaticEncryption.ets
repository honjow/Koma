import { asset } from '@kit.AssetStoreKit'
import { util } from '@kit.ArkTS'
import { BusinessError } from '@kit.BasicServicesKit'
import { BACKUP_PASSPHRASE_MIN_LENGTH } from './BackupEncryptionService'

const ASSET_NOT_FOUND = 24000002
const PASSPHRASE_MAX_BYTES = 1024

/** Presence of this local Asset is the encryption setting. Updating it cannot
 * leave a separately persisted flag behind. Never interpret read errors as off. */
function passphraseIdentity(): asset.AssetMap {
  const values: asset.AssetMap = new Map<asset.Tag, asset.Value>()
  values.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto('koma.backup.automatic.passphrase'))
  return values
}

export async function readAutomaticBackupPassphrase(): Promise<string | undefined> {
  const query = passphraseIdentity()
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
  try {
    const result = await asset.query(query)
    if (result.length === 0) return undefined
    const bytes = result[0].get(asset.Tag.SECRET)
    if (!(bytes instanceof Uint8Array)) throw new Error('backup_auto_passphrase_unavailable')
    const text = util.TextDecoder.create('utf-8', { fatal: true, ignoreBOM: true }).decodeToString(bytes)
    if (text.length < BACKUP_PASSPHRASE_MIN_LENGTH) throw new Error('backup_auto_passphrase_unavailable')
    return text
  } catch (error) {
    if ((error as BusinessError).code === ASSET_NOT_FOUND) return undefined
    throw new Error('backup_auto_passphrase_unavailable')
  }
}

export async function saveAutomaticBackupPassphrase(passphrase?: string): Promise<void> {
  const values = passphraseIdentity()
  if (passphrase === undefined) {
    try { await asset.remove(values) } catch (error) {
      if ((error as BusinessError).code !== ASSET_NOT_FOUND) throw new Error('backup_auto_passphrase_save_failed')
    }
    return
  }
  if (passphrase.length < BACKUP_PASSPHRASE_MIN_LENGTH) throw new Error('backup_passphrase_too_short')
  const secret = new util.TextEncoder().encodeInto(passphrase)
  if (secret.byteLength > PASSPHRASE_MAX_BYTES) throw new Error('backup_auto_passphrase_too_long')
  values.set(asset.Tag.SECRET, secret)
  values.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED)
  values.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE)
  try { await asset.add(values) } catch (_error) { throw new Error('backup_auto_passphrase_save_failed') }
}
