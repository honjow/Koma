import { execFile } from 'node:child_process'
import { constants, createHash, createPrivateKey, createPublicKey, sign, verify, X509Certificate } from 'node:crypto'
import { mkdtemp, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { promisify } from 'node:util'

const run = promisify(execFile)
const OAUTH_TOKEN = 'https://oauth-login.cloud.huawei.com/oauth2/v3/token'
const OAUTH_INFO = 'https://oauth-api.cloud.huawei.com/rest.php?nsp_fmt=JSON&nsp_svc=huawei.oauth2.user.getTokenInfo'
const PROFILE = 'https://oauth-api.cloud.huawei.com/rest.php?nsp_fmt=JSON&nsp_svc=GOpen.User.getInfo'
const DISCOVERY = 'https://oauth-login.cloud.huawei.com/.well-known/openid-configuration'
const ISSUER = 'https://accounts.huawei.com'
const IAP = 'https://iap.cloud.huawei.com'
const IAP_CERT_OID = [1, 3, 6, 1, 4, 1, 2011, 2, 415, 1, 1]

const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url')
export const sha256 = (value) => createHash('sha256').update(value).digest('hex')

export class MembershipError extends Error {
  constructor(status, message) {
    super(message)
    this.status = status
  }
}

async function send(url, headers, body) {
  let response
  try {
    response = await fetch(url, { method: 'POST', headers, body, redirect: 'error', signal: AbortSignal.timeout(10_000) })
  } catch {
    throw new MembershipError(502, 'provider_unavailable')
  }
  if (response.status >= 500 || response.status === 429) throw new MembershipError(502, 'provider_unavailable')
  if (!response.ok) throw new MembershipError(422, 'provider_rejected')
  try {
    return await response.json()
  } catch {
    throw new MembershipError(502, 'invalid_provider_response')
  }
}

const form = (url, body) => send(url, { 'Content-Type': 'application/x-www-form-urlencoded' }, new URLSearchParams(body))

export function huaweiAccount({ clientId, clientSecret }) {
  return async (authorizationCode) => {
    const credential = await form(OAUTH_TOKEN, {
      grant_type: 'authorization_code', code: authorizationCode, client_id: clientId, client_secret: clientSecret,
    })
    if (typeof credential.access_token !== 'string') throw new MembershipError(401, 'invalid_authorization')
    const info = await form(OAUTH_INFO, { access_token: credential.access_token, open_id: 'OPENID' })
    if (String(info.client_id) !== clientId || typeof info.open_id !== 'string' || !info.open_id) {
      throw new MembershipError(401, 'invalid_authorization')
    }
    let profile
    if (typeof info.scope === 'string' && info.scope.split(/[ ,]+/).includes('profile')) {
      try {
        profile = await form(PROFILE, { access_token: credential.access_token, getNickName: '1' })
      } catch (error) {
        if (!(error instanceof MembershipError)) throw error
      }
    }
    const avatar = profile?.headPictureURL
    return {
      openId: info.open_id,
      name: typeof profile?.displayName === 'string' ? profile.displayName.slice(0, 100) : '',
      avatar: typeof avatar === 'string' && avatar.startsWith('https://') ? avatar.slice(0, 1024) : '',
    }
  }
}

async function loadHuaweiPublicKeys() {
  const options = { redirect: 'error', signal: AbortSignal.timeout(8000) }
  const response = await fetch(DISCOVERY, options)
  if (!response.ok) throw new Error('discovery unavailable')
  const configuration = await response.json()
  const keysUrl = new URL(configuration.jwks_uri)
  if (configuration.issuer !== ISSUER || keysUrl.origin !== new URL(DISCOVERY).origin) {
    throw new Error('unexpected JWKS provider')
  }
  const keys = await fetch(keysUrl, options)
  if (!keys.ok) throw new Error('JWKS unavailable')
  return (await keys.json()).keys
}

export function huaweiIdentity(clientId, loadKeys = loadHuaweiPublicKeys, diagnostic = undefined) {
  let publicKeys = new Map()
  let refreshedAt = -Infinity
  let refreshing
  async function refresh() {
    if (!refreshing) {
      refreshing = (async () => {
        const keys = await loadKeys()
        publicKeys = new Map(keys.filter((key) => key.kty === 'RSA' && typeof key.kid === 'string' &&
          (key.use === 'sig' || key.use === undefined)).map((key) => [key.kid, createPublicKey({ key, format: 'jwk' })]))
        refreshedAt = Date.now()
      })().finally(() => { refreshing = undefined })
    }
    return refreshing
  }
  return async (token, nonce) => {
    try {
      const [header, claims, signature, extra] = token.split('.')
      if (!header || !claims || !signature || extra !== undefined ||
          ![header, claims, signature].every((part) => /^[A-Za-z0-9_-]+$/.test(part))) throw new Error('invalid token')
      const jose = JSON.parse(Buffer.from(header, 'base64url'))
      if (jose.alg !== 'PS256' || typeof jose.kid !== 'string' || jose.crit) throw new Error('invalid token header')
      const age = Date.now() - refreshedAt
      if (age > 3600000 || (!publicKeys.has(jose.kid) && age > 60000)) await refresh()
      const key = publicKeys.get(jose.kid)
      if (!key || !verify('sha256', Buffer.from(header + '.' + claims), {
        key, padding: constants.RSA_PKCS1_PSS_PADDING, saltLength: 32,
      }, Buffer.from(signature, 'base64url'))) throw new Error('invalid identity signature')
      const data = JSON.parse(Buffer.from(claims, 'base64url'))
      const now = Math.floor(Date.now() / 1000)
      if (data.iss !== ISSUER || String(data.aud) !== clientId || data.nonce !== nonce ||
          typeof data.openid !== 'string' || !data.openid || !Number.isSafeInteger(data.exp) || data.exp <= now ||
          !Number.isSafeInteger(data.iat) || data.iat > now + 60 || data.iat < now - 600) throw new Error('invalid identity claims')
      return { openId: data.openid, name: typeof data.display_name === 'string' ? data.display_name.slice(0, 100) : '',
        avatar: typeof data.picture === 'string' && data.picture.startsWith('https://') ? data.picture.slice(0, 1024) : '' }
    } catch (error) {
      diagnostic?.(error instanceof Error && [
        'invalid token', 'invalid token header', 'invalid identity signature', 'invalid identity claims',
        'discovery unavailable', 'unexpected JWKS provider', 'JWKS unavailable',
      ].includes(error.message) ? error.message : 'identity_verification_failed')
      throw new MembershipError(401, 'invalid_identity_token')
    }
  }
}

function derChildren(data) {
  const children = []
  for (let cursor = 0; cursor < data.length;) {
    if (cursor + 2 > data.length) throw new Error('invalid DER')
    const tag = data[cursor++]
    let length = data[cursor++]
    if (length & 0x80) {
      const bytes = length & 0x7f
      if (bytes < 1 || bytes > 4 || cursor + bytes > data.length) throw new Error('invalid DER length')
      length = data.readUIntBE(cursor, bytes)
      cursor += bytes
    }
    if (cursor + length > data.length) throw new Error('invalid DER element')
    children.push({ tag, content: data.subarray(cursor, cursor + length) })
    cursor += length
  }
  return children
}

function oidBytes(arcs) {
  const values = [40 * arcs[0] + arcs[1], ...arcs.slice(2)]
  return Buffer.from(values.flatMap((arc) => {
    const bytes = [arc & 127]
    for (let tail = arc >>> 7; tail > 0; tail >>>= 7) bytes.unshift((tail & 127) | 128)
    return bytes
  }))
}

function hasIapExtension(certificate) {
  const [certificateSequence] = derChildren(certificate.raw)
  const [tbs] = derChildren(certificateSequence.content)
  const extensionBlock = derChildren(tbs.content).find(({ tag }) => tag === 0xa3)
  if (!extensionBlock) return false
  const [extensionSequence] = derChildren(extensionBlock.content)
  const expected = oidBytes(IAP_CERT_OID)
  return derChildren(extensionSequence.content).some((extension) => {
    const [oid] = derChildren(extension.content)
    return oid.tag === 6 && oid.content.equals(expected)
  })
}

export function huaweiVerifier(rootPem) {
  const root = new X509Certificate(rootPem)
  const cache = new Map()
  return async (jws) => {
    try {
      if (typeof jws !== 'string' || jws.length > 131072) throw new Error('invalid receipt size')
      const parts = jws.split('.')
      if (parts.length !== 3 || parts.some((part) => !/^[A-Za-z0-9_-]+$/.test(part))) throw new Error('invalid JWS')
      const [header, payload, signature] = parts
      const parsed = JSON.parse(Buffer.from(header, 'base64url'))
      if (parsed.alg !== 'ES256' || parsed.typ !== 'JWT' || parsed.crit ||
          !Array.isArray(parsed.x5c) || parsed.x5c.length !== 3) throw new Error('invalid JWS profile')
      const chainId = sha256(parsed.x5c.join('.'))
      let saved = cache.get(chainId)
      const now = Date.now()
      if (!saved || saved.validUntil <= now) {
        const [leaf, middle, suppliedRoot] = parsed.x5c.map((entry) => new X509Certificate(Buffer.from(entry, 'base64')))
        if (!suppliedRoot.raw.equals(root.raw) || !hasIapExtension(leaf) || leaf.ca ||
            leaf.publicKey.asymmetricKeyDetails?.namedCurve !== 'prime256v1') throw new Error('invalid IAP certificate')
        const directory = await mkdtemp(join(tmpdir(), 'koma-iap-'))
        try {
          const path = (name) => join(directory, name)
          await Promise.all([
            writeFile(path('root.pem'), root.toString()),
            writeFile(path('intermediate.pem'), middle.toString()),
            writeFile(path('leaf.pem'), leaf.toString()),
          ])
          await run('openssl', ['verify', '-trusted', path('root.pem'), '-untrusted', path('intermediate.pem'),
            path('leaf.pem')], { timeout: 3000, maxBuffer: 4096 })
        } finally {
          await rm(directory, { recursive: true, force: true })
        }
        saved = {
          publicKey: leaf.publicKey,
          validUntil: Math.min(now + 60_000, ...[leaf, middle, root].map((cert) => Date.parse(cert.validTo))),
        }
        if (cache.size >= 16) cache.delete(cache.keys().next().value)
        cache.set(chainId, saved)
      }
      const rawSignature = Buffer.from(signature, 'base64url')
      if (rawSignature.length !== 64 || !verify('sha256', Buffer.from(header + '.' + payload),
        { key: saved.publicKey, dsaEncoding: 'ieee-p1363' }, rawSignature)) throw new Error('invalid IAP signature')
      return JSON.parse(Buffer.from(payload, 'base64url'))
    } catch {
      throw new MembershipError(422, 'invalid_iap_signature')
    }
  }
}

export function huaweiIap(config, verifier) {
  const privateKey = createPrivateKey(config.privateKey)
  if (privateKey.asymmetricKeyDetails?.namedCurve !== 'prime256v1') throw new Error('expected P-256 IAP key')
  async function call(path, order) {
    const body = JSON.stringify({ purchaseToken: order.purchaseToken, purchaseOrderId: order.purchaseOrderId })
    const now = Math.floor(Date.now() / 1000)
    const header = encode({ alg: 'ES256', typ: 'JWT', kid: config.keyId })
    const payload = encode({ iss: config.issuer, aud: 'iap-v1', aid: config.appId, iat: now, exp: now + 120,
      digest: sha256(body) })
    const signingInput = header + '.' + payload
    const signature = sign('sha256', Buffer.from(signingInput), { key: privateKey, dsaEncoding: 'ieee-p1363' })
    const data = await send(IAP + path, {
      Accept: 'application/json', 'Content-Type': 'application/json;charset=UTF-8',
      Authorization: 'Bearer ' + signingInput + '.' + signature.toString('base64url'),
    }, body)
    if (String(data.responseCode) !== '0') throw new MembershipError(502, 'iap_status_unavailable')
    return data
  }
  const query = async (order, subscription) => {
    const path = subscription ? '/subscription/harmony/v1/application/subscription/status/query' :
      '/order/harmony/v1/application/order/status/query'
    const data = await call(path, order)
    return verifier(subscription ? data.jwsSubGroupStatus : data.jwsPurchaseOrder)
  }
  query.confirm = async (order, subscription) => {
    const category = subscription ? 'subscription' : 'order'
    await call('/' + category + '/harmony/v1/application/purchase/shipped/confirm', order)
  }
  return query
}
