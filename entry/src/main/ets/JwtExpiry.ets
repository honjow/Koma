import { buffer, util } from '@kit.ArkTS'

// An unverified expiry is only a hint for scheduling a refresh. The server
// authenticates the token. Never use its decoded claims to select an account.
export function jwtExpiryMs(token: string): number | undefined {
  if (token.length > 8192 || !/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(token)) return undefined
  try {
    let payload = token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/')
    payload = payload.padEnd(Math.ceil(payload.length / 4) * 4, '=')
    const bytes = new util.Base64Helper().decodeSync(payload)
    const claims = JSON.parse(buffer.from(bytes).toString('utf8')) as Record<string, Object>
    const exp = claims?.['exp']
    if (typeof exp !== 'number' || !Number.isSafeInteger(exp * 1000) || !Number.isInteger(exp) || exp <= 0) return undefined
    return exp * 1000
  } catch (_error) { return undefined }
}
