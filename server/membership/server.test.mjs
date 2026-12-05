import assert from 'node:assert/strict'
import { once } from 'node:events'
import { constants, generateKeyPairSync, sign } from 'node:crypto'
import test from 'node:test'
import { createMembershipServer } from './server.mjs'
import { huaweiIdentity } from './huawei.mjs'

const APP = { environment: 'SANDBOX', applicationId: 'example-app', packageName: 'com.honjow.koma' }
const SKU = { id: 'example-month', type: 2, groupId: 'example', benefits: ['Example benefit'] }

async function fixture(t) {
  const providerStates = new Map()
  const signed = new Map()
  const usedCodes = new Set()
  const server = createMembershipServer({
    appId: APP.applicationId, packageName: APP.packageName, environment: APP.environment,
    identitySecret: Buffer.alloc(32, 7), dbPath: ':memory:', products: [SKU],
  }, {
    authenticate: async ({ authorizationCode: code }) => {
      assert(!usedCodes.has(code), 'provider rejects replayed codes')
      usedCodes.add(code)
      const openId = code.split('/')[0]
      return { openId, name: openId, avatar: '' }
    },
    verify: async (data) => {
      assert(signed.has(data), 'mock envelope must be registered explicitly')
      return signed.get(data)
    },
    lookup: async (order) => {
      assert(providerStates.has(order.purchaseToken))
      return providerStates.get(order.purchaseToken)
    },
  })
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  t.after(async () => { await new Promise((resolve) => server.close(resolve)) })
  const base = 'http://127.0.0.1:' + server.address().port
  const ask = async (path, { token, method = 'GET', body } = {}) => {
    const response = await fetch(base + path, {
      method,
      headers: { ...(token && { Authorization: 'Bearer ' + token }), ...(body && { 'Content-Type': 'application/json' }) },
      body: body && JSON.stringify(body),
    })
    return { status: response.status, data: await response.json() }
  }
  async function login(code) {
    const handshake = await ask('/auth/challenge', { method: 'POST' })
    const response = await ask('/session', { method: 'POST', body: { idToken: 'fixture-token',
      nonce: handshake.data.nonce, authorizationCode: code } })
    assert.equal(response.status, 200)
    return response.data.token
  }
  async function prepare(token) {
    const response = await ask('/purchase', { token, method: 'POST', body: { productId: SKU.id } })
    assert.equal(response.status, 200)
    assert(response.data.sandbox)
    return response.data.developerPayload
  }
  function receipt(name, owner, env = APP.environment) {
    const order = { ...APP, environment: env, purchaseOrderId: name + ':1', purchaseToken: name,
      productId: SKU.id, productType: SKU.type, purchaseTime: Date.now() - 1000, signedTime: Date.now() - 1000,
      developerPayload: owner, finishStatus: '2' }
    const state = { ...APP, environment: env, subGroupId: SKU.groupId, lastSubscriptionStatus: {
      subGroupGenerationId: name + ':generation',
      status: '1', expiresTime: Date.now() + 60000, renewalInfo: { autoRenewStatusCode: '1' },
      lastPurchaseOrder: order,
    } }
    signed.set(name, state)
    providerStates.set(name, structuredClone(state))
    return JSON.stringify({ jwsSubscriptionStatus: name })
  }
  const claim = (token, purchaseData) =>
    ask('/receipt', { token, method: 'POST', body: { purchaseData, acknowledge: true } })
  return { ask, login, prepare, receipt, claim, signed, providerStates }
}

test('only the purchasing account can claim a genuine order; replay and cross-device restore are idempotent', async (t) => {
  const p = await fixture(t)
  const owner = await p.login('owner/first')
  const other = await p.login('other/first')
  const binding = await p.prepare(owner)
  const data = p.receipt('purchase', binding)
  assert.equal((await p.claim(other, data)).status, 409, 'first upload must not decide ownership')
  const granted = await p.claim(owner, data)
  assert.equal(granted.status, 200)
  assert.equal(granted.data.finish.purchaseOrderId, 'purchase:1')
  assert.deepEqual(granted.data.account.benefits, SKU.benefits)
  assert.equal((await p.claim(owner, data)).data.account.expiresAt, granted.data.account.expiresAt)
  const onNewDevice = await p.login('owner/second')
  assert.equal((await p.ask('/account', { token: onNewDevice })).data.active, true)
  assert.equal((await p.ask('/account', { token: other })).data.active, false)
  assert.equal((await p.ask('/logout', { token: owner, method: 'POST' })).status, 200)
  assert.equal((await p.ask('/account', { token: owner })).status, 401)
  assert.equal((await p.ask('/account', { token: onNewDevice })).data.active, true)
})

test('wrong payment environment is rejected; canceling renewal preserves the term until verified revocation', async (t) => {
  const p = await fixture(t)
  const token = await p.login('member/initial')
  const binding = await p.prepare(token)
  assert.equal((await p.claim(token, p.receipt('outside-sandbox', binding, 'NORMAL'))).status, 422)
  const receipt = p.receipt('subscription', binding)
  assert.equal((await p.claim(token, receipt)).data.account.autoRenews, true)
  p.signed.set('provider-event', { notificationMetaData: { ...APP,
    purchaseToken: 'subscription', currentProductId: SKU.id } })
  const notify = () => p.ask('/iap/notification', { method: 'POST', body: { jwsNotification: 'provider-event' } })
  const status = p.providerStates.get('subscription').lastSubscriptionStatus
  status.renewalInfo.autoRenewStatusCode = '0'
  assert.equal((await notify()).status, 200)
  let account = (await p.ask('/account', { token })).data
  assert(account.active)
  assert(!account.autoRenews)
  status.status = '5'
  status.lastPurchaseOrder.revocationTime = Date.now()
  assert.equal((await notify()).status, 200)
  account = (await p.ask('/account', { token })).data
  assert(!account.active)
  assert.deepEqual(account.benefits, [])
})

test('sessions reject challenge replay and identity tokens for a different audience or nonce', async (t) => {
  const p = await fixture(t)
  const handshake = await p.ask('/auth/challenge', { method: 'POST' })
  const request = { method: 'POST', body: { idToken: 'fixture-token', nonce: handshake.data.nonce,
    authorizationCode: 'person/unique' } }
  assert.equal((await p.ask('/session', request)).status, 200)
  assert.equal((await p.ask('/session', request)).status, 401)
  const { publicKey, privateKey } = generateKeyPairSync('rsa', { modulusLength: 2048 })
  const jwk = publicKey.export({ format: 'jwk' })
  const validate = huaweiIdentity('koma-client', async () => [{ ...jwk, kid: 'test-key' }])
  const epoch = Math.floor(Date.now() / 1000)
  const encode = (object) => Buffer.from(JSON.stringify(object)).toString('base64url')
  const token = (aud, nonce) => {
    const prefix = encode({ alg: 'PS256', kid: 'test-key' }) + '.' + encode({
      iss: 'https://accounts.huawei.com', aud, nonce, openid: 'verified-person', iat: epoch, exp: epoch + 300,
    })
    const sig = sign('sha256', Buffer.from(prefix), { key: privateKey,
      padding: constants.RSA_PKCS1_PSS_PADDING, saltLength: 32 })
    return prefix + '.' + sig.toString('base64url')
  }
  assert.equal((await validate(token('koma-client', 'nonce'), 'nonce')).openId, 'verified-person')
  await assert.rejects(validate(token('another-app', 'nonce'), 'nonce'), /invalid_identity_token/)
  await assert.rejects(validate(token('koma-client', 'old'), 'nonce'), /invalid_identity_token/)
})
