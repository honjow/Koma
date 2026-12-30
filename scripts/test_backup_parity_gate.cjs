const { test } = require('node:test')
const assert = require('node:assert/strict')
const path = require('node:path')
const policy = require('./backup_settings_policy.json')
const { checkColumns } = require('./backup_storage_inventory.cjs')
const { assetStore, cookieManager, mkdir } = require('./backup_roundtrip_fixture.cjs')
const { assertParity, assertPlaintextSafe, canonicalDeviceSnapshot, withDevices, seed, encode, restore } =
  require('./check_backup_roundtrip_parity.cjs')

test('ALTER TABLE, changed shelf field and dropped local footprint cannot pass parity', () => withDevices(async create => {
  const source = await create()
  await seed(source, 'negative')
  const expected = await canonicalDeviceSnapshot(source)
  const target = await create()
  await restore(target, await encode(source, true))
  assertParity(await canonicalDeviceSnapshot(target), expected)

  target.db.executeSync("UPDATE shelf_works SET title = 'wrong'")
  assert.throws(() => checkColumns(target.db, { ...policy, deviceOnlyTableColumns: {
    ...policy.deviceOnlyTableColumns, shelf_works: 'title',
  } }), /Duplicate column: shelf_works\.title/)
  const changed = await canonicalDeviceSnapshot(target)
  assert.throws(() => assertParity(changed, expected), /tables\.shelf_works\.0\.title/)
  target.db.executeSync("DELETE FROM work_footprints_local WHERE source_id = ''")
  const missing = await canonicalDeviceSnapshot(target)
  assert.throws(() => assertParity(missing, changed), /tables\.work_footprints_local/)
  target.db.executeSync('ALTER TABLE shelf_works ADD COLUMN future_setting TEXT')
  assert.throws(() => checkColumns(target.db, policy), /Unclassified column: shelf_works\.future_setting/)

  // Reproduce the old unconditional mkdir on the parent left by a real restore.
  const parent = path.join(target.context.cacheDir, 'backup-restore-attachments')
  await assert.rejects(mkdir(parent, true), { code: 13900015 })
}))

test('group Asset mutations reject critical labels (401), oversized secrets, duplicates and missing rows', async () => {
  const asset = assetStore(new Map())
  const key = new Map([['ALIAS', Buffer.from('test')], ['GROUP_ID', Buffer.from('group')]])
  const saved = new Map([...key, ['SECRET', Buffer.alloc(1024)], ['CONFLICT_RESOLUTION', 'THROW_ERROR']])
  await asset.add(saved)
  await assert.rejects(asset.add(saved), { code: 24000003 })
  await assert.rejects(asset.update(key, new Map([['SECRET', Buffer.alloc(1025)]])), { code: 401 })
  for (const n of [1, 2, 3, 4]) {
    const invalid = new Map([...key, ['DATA_LABEL_CRITICAL_' + n, Buffer.from('label')]])
    await assert.rejects(asset.update(invalid, new Map([['SECRET', Buffer.from('changed')]])), { code: 401 })
    await assert.rejects(asset.remove(invalid), { code: 401 })
  }
  assert.equal((await asset.query(key))[0].get('SECRET').length, 1024)
  await asset.remove(key)
  for (const action of ['query', 'remove', 'update']) await assert.rejects(asset[action](key), { code: 24000002 })
})

test('parent cookie precedes host slot, login stays scoped, invalid cookies fail with 17100005', () => {
  const jar = cookieManager()
  const host = 'https://reader.example.invalid/'
  const login = host + 'login'
  jar.configCookieSync(host, 'sid=host; Path=/')
  jar.configCookieSync(host, 'sid=parent; Domain=.example.invalid; Path=/')
  jar.configCookieSync(login, 'sid=login; Path=/login')
  assert.equal(jar.fetchCookieSync(login), 'sid=login; sid=parent; sid=host; ')
  assert.equal(jar.fetchCookieSync(login + 'other'), 'sid=parent; sid=host; ')
  jar.configCookieSync(host, 'sid=; Max-Age=0; Path=/')
  assert.equal(jar.fetchCookieSync(login), 'sid=login; sid=parent; ')
  for (const line of ['__Host-id=bad; Secure; Path=/login', 'sid=bad value; Path=/']) {
    assert.throws(() => jar.configCookieSync(login, line), { code: 17100005 })
  }
})

test('plaintext guard rejects nested secrets and URL userinfo without printing the value', () => {
  for (const row of [{ apiKey: 'unsafe' }, { refreshToken: 'unsafe' }, { password: 'unsafe' },
    { cookie: 'unsafe' }, { sensitiveData: {} }, { address: 'https://unsafe@example.invalid/' }, { data: 'secret-unsafe' }]) {
    assert.throws(() => assertPlaintextSafe({ embedded: JSON.stringify(row) }),
      err => err.message.startsWith('Plaintext credential') && !err.message.includes('unsafe'))
  }
})
