import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { constants, generateKeyPairSync, sign, X509Certificate } from 'node:crypto'
import { once } from 'node:events'
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'
import { createMembershipServer } from './server.mjs'
import { huaweiIdentity, huaweiVerifier } from './huawei.mjs'

const APP = { environment: 'SANDBOX', applicationId: 'example-app', packageName: 'com.honjow.koma' }
const SKU = { id: 'example-month', type: 2, groupId: 'example', benefits: ['Example benefit'] }
const encode = (object) => Buffer.from(JSON.stringify(object)).toString('base64url')

async function listen(t, server) {
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  t.after(async () => { await new Promise((resolve) => server.close(resolve)) })
  const base = 'http://127.0.0.1:' + server.address().port
  return async (path, { token, method = 'GET', body } = {}) => {
    const response = await fetch(base + path, {
      method,
      headers: { ...(token && { Authorization: 'Bearer ' + token }), ...(body && { 'Content-Type': 'application/json' }) },
      body: body && JSON.stringify(body),
    })
    return { status: response.status, data: await response.json() }
  }
}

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
  const ask = await listen(t, server)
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

test('verified Huawei test notifications check the callback without looking up a purchase', async (t) => {
  const directory = await mkdtemp(join(tmpdir(), 'koma-iap-test-'))
  t.after(() => rm(directory, { recursive: true, force: true }))
  const crypto = (...args) => execFileSync('openssl', args, { cwd: directory, stdio: 'pipe' })
  const newKey = ['-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256', '-nodes']
  crypto('req', '-x509', ...newKey, '-days', '1', '-subj', '/CN=IAP Test Root', '-keyout', 'root.key',
    '-out', 'root.pem', '-addext', 'basicConstraints=critical,CA:TRUE')
  await writeFile(join(directory, 'ca.ext'), 'basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign\n')
  await writeFile(join(directory, 'iap.ext'), 'basicConstraints=critical,CA:FALSE\n1.3.6.1.4.1.2011.2.415.1.1=ASN1:NULL\n')
  crypto('req', '-new', ...newKey, '-subj', '/CN=IAP Test Issuer', '-keyout', 'issuer.key', '-out', 'issuer.csr')
  crypto('x509', '-req', '-in', 'issuer.csr', '-CA', 'root.pem', '-CAkey', 'root.key', '-set_serial', '2',
    '-days', '1', '-extfile', 'ca.ext', '-out', 'issuer.pem')
  crypto('req', '-new', ...newKey, '-subj', '/CN=IAP Test Signer', '-keyout', 'leaf.key', '-out', 'leaf.csr')
  crypto('x509', '-req', '-in', 'leaf.csr', '-CA', 'issuer.pem', '-CAkey', 'issuer.key', '-set_serial', '3',
    '-days', '1', '-extfile', 'iap.ext', '-out', 'leaf.pem')
  const [leaf, issuer, root, key] = await Promise.all(['leaf.pem', 'issuer.pem', 'root.pem', 'leaf.key']
    .map((filename) => readFile(join(directory, filename))))
  const x5c = [leaf, issuer, root].map((certificate) => new X509Certificate(certificate).raw.toString('base64'))
  const header = encode({ alg: 'ES256', typ: 'JWT', x5c })
  const event = {
    notificationType: 'TEST', notificationVersion: 'v3', signedTime: Date.now(), notificationRequestId: 'test-request',
    notificationMetaData: { environment: 'NORMAL', applicationId: APP.applicationId, packageName: 'testPackageName',
      type: 0, purchaseToken: 'testPurchaseToken' + APP.applicationId, purchaseOrderId: 'testPurchaseOrderId' + APP.applicationId },
  }
  const signed = (message) => {
    const input = header + '.' + encode(message)
    const signature = sign('sha256', Buffer.from(input), { key, dsaEncoding: 'ieee-p1363' }).toString('base64url')
    return input + '.' + signature
  }
  let lookups = 0
  const ask = await listen(t, createMembershipServer({
    appId: APP.applicationId, packageName: APP.packageName, environment: 'NORMAL',
    identitySecret: Buffer.alloc(32, 7), dbPath: ':memory:', products: [],
  }, { verify: huaweiVerifier(root), lookup: async () => { lookups += 1 } }))
  const notify = (jwsNotification) =>
    ask('/iap/notification', { method: 'POST', body: { jwsNotification } })
  const notice = signed(event)
  const signature = notice.split('.')[2]
  const modified = encode({ notificationType: 'TEST' })
  assert.deepEqual(await notify(header + '.' + modified + '.' + signature),
    { status: 422, data: { error: 'invalid_iap_signature' } })
  assert.deepEqual(await notify(signed({ ...event, notificationMetaData: { ...event.notificationMetaData,
    applicationId: 'another-app' } })), { status: 422, data: { error: 'wrong_test_notification_application' } })
  assert.equal((await notify(notice)).status, 200)
  assert.equal(lookups, 0)
})
