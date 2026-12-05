import { createHmac, randomBytes } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { resolve } from 'node:path'
import { DatabaseSync } from 'node:sqlite'
import { pathToFileURL } from 'node:url'
import { huaweiAccount, huaweiIdentity, huaweiIap, huaweiVerifier, MembershipError, sha256 } from './huawei.mjs'

const SESSION_MS = 30 * 24 * 60 * 60 * 1000
const MAX_BODY = 160 * 1024
const PRODUCT_TYPES = [1, 2, 3]

function assert(condition, status, message) {
  if (!condition) throw new MembershipError(status, message)
}

function nonEmptyString(value, maxBytes = 256) {
  return typeof value === 'string' && value.length > 0 && Buffer.byteLength(value) <= maxBytes
}

async function bodyJSON(request) {
  assert(request.headers['content-type']?.split(';')[0] === 'application/json', 415, 'json_required')
  const chunks = []
  let size = 0
  for await (const chunk of request) {
    size += chunk.length
    assert(size <= MAX_BODY, 413, 'request_too_large')
    chunks.push(chunk)
  }
  try {
    const json = JSON.parse(Buffer.concat(chunks))
    assert(json && typeof json === 'object' && !Array.isArray(json), 400, 'invalid_body')
    return json
  } catch {
    throw new MembershipError(400, 'invalid_body')
  }
}

function openStore(config) {
  const db = new DatabaseSync(config.dbPath)
  db.exec(`
    PRAGMA busy_timeout = 3000;
    PRAGMA journal_mode = WAL;
    CREATE TABLE IF NOT EXISTS deployment (identity TEXT PRIMARY KEY);
    CREATE TABLE IF NOT EXISTS accounts (
      owner TEXT PRIMARY KEY, billing TEXT UNIQUE NOT NULL, name TEXT NOT NULL, avatar TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS sessions (
      token_hash TEXT PRIMARY KEY, owner TEXT NOT NULL, expires_at INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS sessions_owner ON sessions (owner);
    CREATE TABLE IF NOT EXISTS login_challenges (nonce_hash TEXT PRIMARY KEY, expires_at INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS order_owners (
      purchase_token TEXT PRIMARY KEY, owner TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS subscription_owners (
      generation TEXT PRIMARY KEY, owner TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS rights (
      entitlement TEXT PRIMARY KEY, owner TEXT NOT NULL, product_id TEXT NOT NULL,
      order_id TEXT NOT NULL, purchase_token TEXT NOT NULL, expires_at INTEGER NOT NULL,
      active INTEGER NOT NULL, auto_renews INTEGER NOT NULL, signed_at INTEGER NOT NULL, checked_at INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS rights_owner ON rights (owner);
  `)
  const identity = config.packageName + ':' + config.appId + ':' + config.environment
  try {
    transaction(db, () => {
      const saved = db.prepare('SELECT identity FROM deployment LIMIT 1').get()
      if (saved && saved.identity !== identity) throw new Error('database belongs to another application or payment environment')
      if (!saved) db.prepare('INSERT INTO deployment VALUES (?)').run(identity)
    })
  } catch (error) {
    db.close()
    throw error
  }
  return db
}

function transaction(db, operation) {
  db.exec('BEGIN IMMEDIATE')
  try {
    const result = operation()
    db.exec('COMMIT')
    return result
  } catch (error) {
    db.exec('ROLLBACK')
    throw error
  }
}

function productsFromConfig(values) {
  const products = new Map()
  assert(Array.isArray(values) && values.length <= 200, 500, 'invalid_product_configuration')
  for (const value of values) {
    assert(nonEmptyString(value?.id) && !products.has(value.id) && PRODUCT_TYPES.includes(value.type) &&
      Array.isArray(value.benefits) && value.benefits.every((label) => nonEmptyString(label, 512)) &&
      (value.type !== 2 || nonEmptyString(value.groupId)) &&
      (value.type !== 3 || (Number.isSafeInteger(value.durationDays) && value.durationDays > 0 &&
        value.durationDays <= 3650)), 500, 'invalid_product_configuration')
    products.set(value.id, value)
  }
  return products
}

export function createMembershipServer(config, providers) {
  assert(['SANDBOX', 'NORMAL'].includes(config.environment), 500, 'invalid_payment_environment')
  const products = productsFromConfig(config.products)
  if (config.environment === 'NORMAL' && [...products.values()].some((p) => p.type === 2 && p.forSale !== false)) {
    assert([...products.values()].some((p) => p.type === 3 && p.forSale !== false), 500, 'missing_one_off_plan')
  }
  const db = openStore(config)
  const keyed = (domain, value) => createHmac('sha256', config.identitySecret).update(domain + '\0' + value)
    .digest('base64url')

  function accountView(owner) {
    const profile = db.prepare('SELECT name, avatar FROM accounts WHERE owner = ?').get(owner)
    assert(profile, 401, 'signed_out')
    const active = db.prepare('SELECT * FROM rights WHERE owner = ? AND active = 1 AND (expires_at = 0 OR expires_at > ?)')
      .all(owner, Date.now())
    const benefits = new Set(active.flatMap((record) => products.get(record.product_id)?.benefits ?? []))
    return { name: profile.name, avatar: profile.avatar, active: active.length > 0,
      expiresAt: active.some((record) => record.expires_at === 0) ? 0 :
        active.reduce((value, record) => Math.max(value, record.expires_at), 0),
      subscription: active.some((record) => products.get(record.product_id)?.type === 2),
      autoRenews: active.some((record) => record.auto_renews === 1), benefits: [...benefits] }
  }

  function identity(request) {
    const match = /^Bearer ([\w-]{43})$/.exec(request.headers.authorization ?? '')
    assert(match, 401, 'signed_out')
    const tokenHash = sha256(match[1])
    const result = db.prepare('SELECT owner FROM sessions WHERE token_hash = ? AND expires_at > ?')
      .get(tokenHash, Date.now())
    assert(result, 401, 'signed_out')
    return { owner: result.owner, tokenHash }
  }

  function sameApp(signed, packageRequired = true) {
    assert(signed?.environment === config.environment && String(signed.applicationId) === config.appId &&
      (signed.packageName === config.packageName || (!packageRequired && signed.packageName === undefined)),
    422, 'wrong_order_application')
  }

  function signedOrder(order) {
    sameApp(order, false)
    assert(nonEmptyString(order.purchaseOrderId) && nonEmptyString(order.purchaseToken) &&
      nonEmptyString(order.productId) && Number.isSafeInteger(order.purchaseTime) && order.purchaseTime > 0,
    422, 'invalid_order')
    const product = products.get(order.productId)
    assert(product, 422, 'unknown_product')
    if (order.productType !== undefined) assert(Number(order.productType) === product.type, 422, 'wrong_product_type')
    return product
  }

  function confirmedOwner(order, requestedOwner) {
    const prior = db.prepare('SELECT owner FROM order_owners WHERE purchase_token = ?').get(order.purchaseToken)
    const bearing = nonEmptyString(order.developerPayload) ?
      db.prepare('SELECT owner FROM accounts WHERE billing = ?').get(order.developerPayload)?.owner : undefined
    const owner = prior?.owner ?? bearing
    assert(owner && (!prior || !bearing || prior.owner === bearing), 409, 'unbound_order')
    assert(!requestedOwner || requestedOwner === owner, 409, 'wrong_order_owner')
    assert(!order.developerPayload || order.developerPayload === keyed('billing', owner), 409, 'wrong_order_owner')
    return owner
  }

  async function updateRight(locator, ownerHint, expectedProduct, providerType = expectedProduct?.type) {
    const submitTime = Date.now()
    assert(PRODUCT_TYPES.includes(providerType), 422, 'invalid_product_type')
    const subscription = providerType === 2
    const state = await providers.lookup(locator, subscription)
    sameApp(state, subscription)
    const current = subscription ? state.lastSubscriptionStatus : undefined
    const order = subscription ? current?.lastPurchaseOrder : state
    assert(order, 422, 'missing_order_status')
    // Nested subscription orders inherit application/environment from their signed envelope.
    const liveOrder = subscription ? { ...order, packageName: order.packageName ?? state.packageName,
      applicationId: order.applicationId ?? state.applicationId, environment: order.environment ?? state.environment } : order
    const product = signedOrder(liveOrder)
    assert(product.type === providerType, 422, 'wrong_product_type')
    if (subscription) {
      assert(state.subGroupId === product.groupId && (!expectedProduct || state.subGroupId === expectedProduct.groupId),
        422, 'wrong_subscription_group')
    } else {
      assert(liveOrder.purchaseOrderId === locator.purchaseOrderId && liveOrder.purchaseToken === locator.purchaseToken &&
        (!expectedProduct || product.id === expectedProduct.id), 422, 'wrong_order')
    }
    const previous = db.prepare('SELECT owner FROM order_owners WHERE purchase_token = ?').get(locator.purchaseToken)
    const owner = confirmedOwner(liveOrder, ownerHint ?? previous?.owner)
    assert(!previous || previous.owner === owner, 409, 'wrong_order_owner')
    const expiresAt = subscription ? current.expiresTime :
      product.type === 3 ? liveOrder.purchaseTime + product.durationDays * 86400000 : 0
    const subscriptionActive = !subscription || String(current.status) === '1'
    assert(Number.isSafeInteger(expiresAt) && expiresAt >= 0 && (!subscription || expiresAt > 0), 422,
      'missing_order_expiry')
    const signedAt = state.signedTime ?? liveOrder.signedTime
    assert(Number.isSafeInteger(signedAt) && signedAt > 0 && signedAt <= Date.now() + 300000, 422,
      'invalid_order_time')
    const active = !liveOrder.revocationTime && !liveOrder.purchaseOrderRevocationReasonCode &&
      subscriptionActive && (expiresAt === 0 || expiresAt > Date.now())
    const autoRenews = subscription && String(current.renewalInfo?.autoRenewStatusCode) === '1'
    const entitlement = subscription ? 'group:' + state.subGroupId + ':' + owner : 'order:' + liveOrder.purchaseOrderId
    transaction(db, () => {
      assert(confirmedOwner(liveOrder, owner) === owner, 409, 'wrong_owner')
      const locatorOwner = db.prepare('SELECT owner FROM order_owners WHERE purchase_token = ?').get(locator.purchaseToken)
      assert(!locatorOwner || locatorOwner.owner === owner, 409, 'wrong_order_owner')
      if (subscription) {
        assert(nonEmptyString(current.subGroupGenerationId), 422, 'missing_subscription_generation')
        const existing = db.prepare('SELECT owner FROM subscription_owners WHERE generation = ?')
          .get(current.subGroupGenerationId)
        assert(!existing || existing.owner === owner, 409, 'wrong_subscription_owner')
        db.prepare('INSERT OR IGNORE INTO subscription_owners VALUES (?, ?)').run(current.subGroupGenerationId, owner)
      }
      const bind = db.prepare('INSERT OR IGNORE INTO order_owners (purchase_token, owner) VALUES (?, ?)')
      bind.run(locator.purchaseToken, owner)
      bind.run(liveOrder.purchaseToken, owner)
      db.prepare(`
        INSERT INTO rights VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (entitlement) DO UPDATE SET
          product_id = excluded.product_id, order_id = excluded.order_id, purchase_token = excluded.purchase_token,
          expires_at = excluded.expires_at, active = excluded.active, auto_renews = excluded.auto_renews,
          signed_at = excluded.signed_at, checked_at = excluded.checked_at
        WHERE rights.owner = excluded.owner AND (
          excluded.signed_at > rights.signed_at OR
          (excluded.signed_at = rights.signed_at AND excluded.checked_at >= rights.checked_at)
        )
      `).run(entitlement, owner, product.id, liveOrder.purchaseOrderId, liveOrder.purchaseToken, expiresAt,
        Number(active), Number(autoRenews), signedAt, submitTime)
    })
    return { order: liveOrder, active }
  }

  async function receiptOrder(purchaseData) {
    assert(nonEmptyString(purchaseData, 150 * 1024), 400, 'missing_receipt')
    let data
    try { data = JSON.parse(purchaseData) } catch { throw new MembershipError(422, 'invalid_receipt') }
    if (data?.jwsSubscriptionStatus) {
      const state = await providers.verify(data.jwsSubscriptionStatus)
      sameApp(state)
      const order = state.lastSubscriptionStatus?.lastPurchaseOrder
      assert(order, 422, 'missing_order')
      return { ...order, applicationId: state.applicationId, environment: state.environment, packageName: state.packageName }
    }
    return providers.verify(data?.jwsPurchaseOrder)
  }

  async function requestResult(request) {
    const method = request.method
    const path = request.url
    if (method === 'GET' && path === '/healthz') return { ok: true }
    if (method === 'POST' && path === '/auth/challenge') {
      const nonce = randomBytes(32).toString('base64url')
      db.prepare('DELETE FROM login_challenges WHERE expires_at <= ?').run(Date.now())
      db.prepare('INSERT INTO login_challenges VALUES (?, ?)').run(sha256(nonce), Date.now() + 300000)
      return { nonce }
    }
    if (method === 'POST' && path === '/session') {
      const body = await bodyJSON(request)
      assert(nonEmptyString(body.nonce, 64) && nonEmptyString(body.idToken, 8192), 400, 'missing_identity')
      const consumed = db.prepare('DELETE FROM login_challenges WHERE nonce_hash = ? AND expires_at > ?')
        .run(sha256(body.nonce), Date.now())
      assert(consumed.changes === 1, 401, 'expired_or_reused_challenge')
      const account = await providers.authenticate(body)
      const owner = keyed('owner', account.openId)
      const token = randomBytes(32).toString('base64url')
      transaction(db, () => {
        db.prepare(`INSERT INTO accounts VALUES (?, ?, ?, ?)
          ON CONFLICT(owner) DO UPDATE SET name=excluded.name, avatar=excluded.avatar`)
          .run(owner, keyed('billing', owner), account.name, account.avatar)
        db.prepare('DELETE FROM sessions WHERE expires_at <= ?').run(Date.now())
        db.prepare('INSERT INTO sessions VALUES (?, ?, ?)').run(sha256(token), owner, Date.now() + SESSION_MS)
      })
      return { token, account: accountView(owner) }
    }
    if (method === 'POST' && path === '/iap/notification') {
      const body = await bodyJSON(request)
      const event = await providers.verify(body.jwsNotification)
      const meta = event?.notificationMetaData
      if (event?.notificationType === 'TEST') {
        // Huawei's production callback probe uses a fixed package name and has no real order.
        assert(config.environment === 'NORMAL' && event.notificationVersion === 'v3' &&
          meta?.environment === config.environment && String(meta.applicationId) === config.appId &&
          meta.packageName === 'testPackageName', 422, 'wrong_test_notification_application')
        return { responseCode: '0' }
      }
      sameApp(meta)
      assert(nonEmptyString(meta.purchaseToken), 422, 'invalid_event')
      const known = db.prepare('SELECT owner FROM order_owners WHERE purchase_token = ?').get(meta.purchaseToken)
      const record = db.prepare('SELECT order_id, product_id FROM rights WHERE purchase_token = ?').get(meta.purchaseToken)
      const purchaseOrderId = meta.purchaseOrderId ?? record?.order_id
      const product = products.get(meta.currentProductId ?? record?.product_id)
      const type = product?.type ?? Number(meta.type)
      if (PRODUCT_TYPES.includes(type) && nonEmptyString(purchaseOrderId)) {
        const delivery = await updateRight({ purchaseOrderId, purchaseToken: meta.purchaseToken }, known?.owner, product, type)
        if (delivery.active && delivery.order.needFinish === true && delivery.order.finishStatus !== '1') {
          await providers.lookup.confirm?.(delivery.order, type === 2)
        }
      }
      return { responseCode: '0' }
    }
    const session = identity(request)
    if (method === 'GET' && path === '/account') {
      // Notifications may be lost in sandbox. A returning member also triggers a bounded authoritative refresh.
      const due = db.prepare(`SELECT * FROM rights WHERE owner = ? AND checked_at < ?
        AND (active = 1 OR expires_at > ?) ORDER BY checked_at LIMIT 6`)
        .all(session.owner, Date.now() - 300000, Date.now() - 30 * 86400000)
      await Promise.allSettled(due.map((row) => {
        const product = products.get(row.product_id)
        return product ? updateRight({ purchaseOrderId: row.order_id, purchaseToken: row.purchase_token },
          session.owner, product) : undefined
      }))
      return accountView(session.owner)
    }
    if (method === 'POST' && path === '/logout') {
      db.prepare('DELETE FROM sessions WHERE token_hash = ?').run(session.tokenHash)
      return { ok: true }
    }
    if (method === 'DELETE' && path === '/account') {
      transaction(db, () => {
        db.prepare('DELETE FROM sessions WHERE owner = ?').run(session.owner)
        db.prepare('DELETE FROM accounts WHERE owner = ?').run(session.owner)
      })
      return { ok: true }
    }
    if (method === 'GET' && path === '/catalog') {
      return { products: [...products.values()].filter((product) => product.forSale !== false)
        .map(({ id, type, groupId }) => ({ id, type, groupId })) }
    }
    if (method === 'POST' && path === '/purchase') {
      const body = await bodyJSON(request)
      assert(products.has(body.productId) && products.get(body.productId).forSale !== false, 404, 'unknown_product')
      assert(!accountView(session.owner).active, 409, 'already_has_membership')
      return { developerPayload: keyed('billing', session.owner), sandbox: config.environment === 'SANDBOX' }
    }
    if (method === 'POST' && path === '/receipt') {
      const body = await bodyJSON(request)
      const order = await receiptOrder(body.purchaseData)
      const product = signedOrder(order)
      confirmedOwner(order, session.owner)
      const delivery = await updateRight(order, session.owner, product)
      const account = accountView(session.owner)
      const paid = delivery.order
      const finish = body.acknowledge === true && delivery.active && paid.finishStatus !== '1' &&
        paid.purchaseOrderId === order.purchaseOrderId ? { productType: product.type,
          purchaseOrderId: paid.purchaseOrderId, purchaseToken: paid.purchaseToken } : undefined
      return { account, finish }
    }
    throw new MembershipError(404, 'not_found')
  }

  const server = createServer({ requestTimeout: 15000, headersTimeout: 10000 }, async (request, response) => {
    response.setHeader('Content-Type', 'application/json; charset=utf-8')
    response.setHeader('Cache-Control', 'no-store')
    if (config.diagnostics) response.on('finish', () => {
      const route = /^\/(healthz|auth\/challenge|session|account|logout|catalog|purchase|receipt|iap\/notification)$/.test(request.url)
      console.log(request.method, route ? request.url : '/unknown', response.statusCode)
    })
    try {
      response.end(JSON.stringify(await requestResult(request)))
    } catch (error) {
      response.statusCode = error instanceof MembershipError ? error.status : 500
      response.end(JSON.stringify({ error: error instanceof MembershipError ? error.message : 'internal_error' }))
    }
  })
  server.on('close', () => db.close())
  return server
}

if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url) {
  process.umask(0o077)
  const required = (name) => {
    const value = process.env[name]
    if (!value) throw new Error('Missing ' + name)
    return value
  }
  const config = {
    appId: required('KOMA_HUAWEI_APP_ID'), packageName: 'com.honjow.koma',
    dbPath: required('KOMA_MEMBERSHIP_DB'), identitySecret: Buffer.from(required('KOMA_MEMBERSHIP_IDENTITY_KEY'), 'base64'),
    environment: process.env.KOMA_IAP_ENV || 'SANDBOX', products: JSON.parse(process.env.KOMA_IAP_PRODUCTS || '[]'),
    diagnostics: process.env.KOMA_IAP_ENV === 'SANDBOX' && process.env.KOMA_MEMBERSHIP_DIAGNOSTICS === 'true',
  }
  if (config.identitySecret.length < 32) throw new Error('KOMA_MEMBERSHIP_IDENTITY_KEY must have at least 32 bytes')
  const clientId = required('KOMA_ACCOUNT_CLIENT_ID')
  const signedIdentity = huaweiIdentity(clientId, undefined,
    config.diagnostics ? (message) => console.log('account verification:', message) : undefined)
  const codeExchange = process.env.KOMA_ACCOUNT_CLIENT_SECRET ?
    huaweiAccount({ clientId, clientSecret: process.env.KOMA_ACCOUNT_CLIENT_SECRET }) : undefined
  const authenticate = async ({ idToken, nonce, authorizationCode }) => {
    const identity = await signedIdentity(idToken, nonce)
    if (codeExchange && nonEmptyString(authorizationCode, 2048)) {
      const profile = await codeExchange(authorizationCode)
      assert(profile.openId === identity.openId, 401, 'identity_mismatch')
      return profile
    }
    return identity
  }
  // An account-only staging setup can verify native sign-in before the merchant is activated.
  const unavailable = async () => { throw new MembershipError(503, 'payment_not_configured') }
  const verify = config.products.length || process.env.KOMA_IAP_ROOT_CA ?
    huaweiVerifier(readFileSync(required('KOMA_IAP_ROOT_CA'))) : unavailable
  const lookup = config.products.length ? huaweiIap({ appId: config.appId, issuer: required('KOMA_IAP_ISSUER_ID'),
    keyId: required('KOMA_IAP_KEY_ID'), privateKey: readFileSync(required('KOMA_IAP_PRIVATE_KEY')) }, verify) : unavailable
  const port = Number(process.env.PORT || '8780')
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('invalid port')
  createMembershipServer(config, { authenticate, verify, lookup }).listen(port, '127.0.0.1')
}
