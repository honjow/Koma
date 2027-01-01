const assert = require('node:assert/strict')
const crypto = require('node:crypto')
const fs = require('node:fs')
const os = require('node:os')
const { isDeepStrictEqual } = require('node:util')
const path = require('node:path')
const { device, sha256 } = require('./backup_parity_device.cjs')
const { translation, plain } = require('./backup_roundtrip_fixture.cjs')
const { seedSettings } = require('./check_backup_settings.cjs')
const { tableInfo, checkColumns } = require('./backup_storage_inventory.cjs')
const policy = require('./backup_settings_policy.json')

const passphrase = 'offline-only parity password'
const secret = (tag, key) => 'secret-' + tag + '-' + key

async function seed(env, tag, active = false, keepServers = false) {
  const { context, ports, settings, entry, origin, sync } = env
  const token = key => secret(tag, key)
  const old = tag === 'old'
  settings.restoring = true
  const { structuredValues } = seedSettings(settings)
  // Device-only sentinels are exercised by the settings gate, outside this
  // cross-device comparison of portable values.
  for (const values of settings.stores.values()) {
    delete values['test.credential']
    delete values['test.deviceOnly']
  }
  settings.stores.get('koma_appearance_preferences_v1')['appearance.resumeMiniBarMode'] = old ? 'off' : 'read'
  await ports.SourceSubscriptionStorage.saveSourceSubscriptionPreferences(context, {
    url: structuredValues['source_index.url'], repositories: JSON.parse(structuredValues['source_index.repositories.v1']),
  }, true, true)
  const layouts = JSON.parse(structuredValues['reader.layoutPresets.v1'])
  layouts['layout-demo'].pageGapMode = old ? 'compact' : 'none'
  layouts['layout-demo'].name = '分页-' + tag
  layouts['layout-strip'] = { ...layouts['layout-demo'], name: '条漫-' + tag, sortOrder: 1,
    pageMode: 'continuous_scroll', webtoonWidth: old ? 60 : 90, updatedAt: 140 }
  settings.stores.get('koma_reader_preferences_v1')['reader.layoutPresets.v1'] = JSON.stringify(layouts)
  const values = await settings.backup.exportApplicationSettings(context)
  await settings.backup.importApplicationSettings(context, values)
  await env.reader.saveForBackupRestore({ ...ports.ReaderPreferencesStore.DEFAULT_READER_PREFERENCES,
    showReaderClock: !old, showReaderBattery: true, webtoonWidth: old ? 80 : 60, continuousPageGapMode: 'wide',
    pageGapMode: old ? 'wide' : 'none', pageMode: 'double_page', readingDirection: 'right_to_left', zoomStart: 3, imageScaleType: 4 })
  const comicId = 'fixture:' + tag
  await env.reader.restoreBannerOverrides({ [comicId]: 'off' })
  const tracker = new ports.TrackerModels.TrackerPreferencesStore(context)
  settings.stores.set('koma_tracker_preferences_v1', {
    'tracker.autoSyncEnabled': old, 'tracker.updateStrategy': old ? 'on_reader_close' : 'manual',
  })
  await tracker.saveComicMappingsForBackupRestore([{ comicId, providerId: 'anilist', providerTitleId: '12',
    mappingState: 'confirmed', userConfirmed: true, createdAt: 10 }])
  const cover = path.join(context.filesDir, 'comic-custom-covers', tag + '.gif')
  fs.mkdirSync(path.dirname(cover), { recursive: true })
  const gif = Buffer.from('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==', 'base64')
  gif[13] = tag.charCodeAt(0)
  fs.writeFileSync(cover, gif)
  ports.LibraryPersistence.writeLiveLibrarySnapshot(context.filesDir, {
    schemaVersion: ports.LibraryPersistence.LIBRARY_STORE_PERSISTENCE_SCHEMA_VERSION,
    comics: [{ id: comicId, title: '收藏 ' + tag, sourceKind: 'private_library', sourceRuntimeId: 'fixture',
      remoteResourceId: tag, sourceName: 'Fixture', personalNotes: '笔记 ' + tag, categoryIds: ['custom_reading'],
      localMetadata: { titleOverride: tag, authors: ['甲', '乙'] }, sourcePath: '/work/' + tag, sortTitle: tag, preferredDirection: 'right_to_left', chapterCount: 1, pageCount: 10, createdAt: 1, updatedAt: 2, lastImportedAt: 3,
      customCoverUri: 'file://' + cover, coverUri: 'file://' + cover, sourceCoverUri: 'https://fixture.invalid/cover',
      chapters: [{ id: 'chapter', title: '章节', comicId, index: 0, pages: [], sourcePath: '/chapter',
        sortKey: 'chapter', pageCount: 10, createdAt: 1, updatedAt: 2 }] }],
    customCategories: [{ id: 'custom_reading', name: 'Reading', sortOrder: 1, createdAt: 1, updatedAt: 2 }],
  })
  const progress = { comicId, chapterId: 'chapter', pageIndex: 3, totalPages: 10,
    progressRatio: 0.4, updatedAt: 100, completed: false }
  ports.ReaderSessionStore.writeLiveReaderSnapshot(context.filesDir, {
    progress: [progress], sourceHistory: [], chapters: [{ comicId, chapterId: 'chapter', position: progress,
      isRead: false, bookmarked: true, updatedAt: 100 }],
  })
  // The reader records either a URL fingerprint or an archive entry for a page.
  const [web, archive] = ports.PageBookmark.pageAnchors({ chapterId: 'chapter',
    pageIds: ['illustration-' + tag, 'spread-' + tag],
    pageUris: ['https://fixture.invalid/image?page=4', '/local/book.cbz#pages/08.jpg'] })
  const mark = { comicId, chapterId: 'chapter', chapterTitle: '章节', chapterIndex: 2, pageCount: 10,
    createdAt: 1700000000100, updatedAt: 1700000000200 }
  env.db.executeSync('DELETE FROM reader_page_bookmarks')
  ports.PageBookmarkRows.putPageBookmark(env.db, { ...mark, ...web, id: 'web-' + tag,
    sourceIndex: 3, note: '插画 ' + tag, dhash: 'af34982b76dc0185' }, false, 'page-bookmarks/web-' + tag + '.jpg')
  ports.PageBookmarkRows.putPageBookmark(env.db, { ...mark, ...archive, id: 'archive-' + tag,
    sourceIndex: 7, note: '跨页 ' + tag }, !old)
  env.orders.restoreFromBackup({ version: 3, orders: [
    { sourceId: entry.sourceId, workId: comicId, orderedIds: ['second', 'chapter'] },
  ] })
  const event = id => ({ id: crypto.randomUUID(), visitId: crypto.randomUUID(), origin: crypto.randomUUID(),
    form: 'phone', sourceId: 'fixture', mangaId: tag, comicId: id, title: tag, sourceName: 'Fixture',
    coverUri: '', chapter: 'chapter', startedAt: 100, endedAt: 106 })
  await ports.BusinessBackupExport.restoreFootprints(context, [event(comicId),
    { ...event('local:' + tag), sourceId: '', localOnly: true }])

  const ai = translation(env)
  if (!keepServers) ai.llmSources[0].profile.baseUrl = 'https://user:secret-inline@model.invalid/v1'
  ai.sidecarUrl = 'https://sidecar.invalid/path' + (keepServers ? '' : '?apiKey=secret-query')
  const second = structuredClone(ai.llmSources[0])
  Object.assign(second.profile, { sourceProfileId: 'second', displayName: 'Model 2', baseUrl: 'https://model2.invalid/v1' })
  second.apiKey = 'secret-llm2'
  Object.assign(ai.otherConfigurations[0], { sourceProfileId: 'second', apiModel: 'model' })
  ai.llmSources.push(second)
  await env.Store.restoreFromBackup(context, JSON.parse(JSON.stringify(ai).replaceAll('secret-', token(''))))
  const binding = { sourceProfileId: 'connection', sourceRevision: 2, modelId: 'model', reasoningEffort: 'high',
    routeHint: { id: 'model', api: 'chat', textOnly: true } }
  ports.TextAiSettings.TextAiSettings.save(context, { ...binding, targetLanguage: 'ja', detailTranslateScope: 'synopsis_only' })
  ports.ChapterOrderSettings.ChapterOrderSettings.save(context, { ...binding, useDefaultTextModel: false })
  const login = { username: 'fixture', password: token('password') }
  if (!keepServers) {
    await env.server.saveKomga({ ...login, baseUrl: 'https://komga.fixture.invalid', authKind: 'basic' })
    await env.server.saveKavita({ baseUrl: 'https://kavita.fixture.invalid', apiKey: token('kavita') })
    await env.server.saveWebDav({ ...login, baseUrl: 'https://webdav.fixture.invalid' })
    await env.server.saveOpds({ ...login, rootUrl: 'https://opds.fixture.invalid' })
    await env.server.saveSuwayomi('https://suwayomi.fixture.invalid', 'basic', login.username, login.password)
  }
  const pending = { directory: 'https://sync.invalid/dav', ...login }
  const current = { directory: 'https://sync.invalid/active', ...login, password: token('active') }
  if (active) {
    for (const [key, draft] of [['active', current], ['pendingConfiguration', pending]]) {
      sync[key] = { credential: crypto.randomUUID(), endpointIdentity: sha256(JSON.stringify([draft.directory, draft.username])) }
    }
  }
  const wasmBytes = Uint8Array.from([0, 97, 115, 109, 1, 0, 0, 0])
  Object.assign(entry, { manifestId: 'fixture', manifestName: 'Fixture', wasmBytes, wasmByteCount: wasmBytes.length,
    authentication: { kind: 'web', loginUrl: origin + '/login', webToken: {
      version: 1, storageKey: 'access', apiOrigin: origin, verifyPath: '/me', verifyIdentityPath: ['id'],
    } }, capabilities: [] })
  env.persistPackage()
  const url = 'https://plugins.example.invalid/index'
  await env.images.restore({ schemaVersion: 3, subscriptions: [{ url, name: tag, revision: '1', updatedAt: 100,
    packs: [], disabled: old, manifestHashes: { fixture: 'a'.repeat(64) } }],
    installations: [{ origin: url, name: tag, packs: [], plugins: [], disabledRules: ['hidden'],
      pluginSettings: { one: { channels: ['blue', tag], threshold: 2 } } }] })
  ports.SourceSettingsStore.appSourceSettingsStore.importAll({ fixture: { language: tag, columns: 3,
    priority: ['p1:-later', 'p1:+unknown'], headers: ['k1:accept=text/plain'], legacy: 'one,,two', future: ['x', 'y'],
    signatureLink: 'https://example.invalid?signature=example', unsafe: ['k1:cookie=example'] } })
  ports.SourceFilterPreferencesStore.appSourceFilterPreferencesStore.importAll({
    fixture: { search: { genres: ['adventure', tag] }, browse: { completed: true } },
  })
  await ports.SourceSettingObservationStore.appSourceSettingObservationStore.importDuringRestore({ fixture: { genres: ['adventure', tag] } })
  env.queue.restoreSnapshotText(JSON.stringify({ schemaVersion: 1, entries: [
    { comicId, chapterId: 'chapter', status: 'queued', automatic: true, requestId: 'queue-' + tag,
      pageCount: 10, downloadedPageCount: 0, updatedAt: 123 },
  ], preferences: { foregroundConcurrencyLimit: 7, wifiOnly: true, isPaused: false } }))
  const source = { sourceId: entry.sourceId, storageIdentity: entry.sessionStorageIdentity }
  const account = providerId => ({ providerId, status: 'connected', credentialAccountKey: 'fixture' })
  const undo = env.undo()
  await env.sensitive.restoreBackupSensitiveData(context, {
    schemaVersion: 1, webDavConnections: { pending, active: active ? current : undefined },
    tracker: { accounts: [
      { account: account('bangumi'), accessToken: token('tracker'), refreshToken: token('refresh'), bangumiOAuth: token('oauth') },
      { account: account('anilist'), accessToken: token('tracker-large').repeat(140) },
    ], providerOAuthConfigs: [{ providerId: 'bangumi', clientId: 'fixture' }] },
    sourceCredentials: [false, true].map(webToken => ({ ...source, sourceVersion: '1', webToken,
      value: webToken ? 'e30.' + Buffer.from('{"exp":4102444800}').toString('base64url') + '.' + token('webToken') : token('private').repeat(140) })),
    sourceWebSessions: ['/', '/login'].map(url => ({ ...source, origin, url: origin + url,
      cookie: 'sid=' + token(url === '/' ? 'cookie' : 'login'), userAgent: 'fixture-' + tag })),
  }, undo)
  await undo.finish()
  settings.restoring = false
}

async function encode(env, encrypted) {
  const { bytes } = await env.service.encodeNewBackup(env.parts, encrypted ? passphrase : undefined)
  const file = path.join(env.context.filesDir, crypto.randomUUID() + '.komabk')
  fs.writeFileSync(file, Buffer.from(bytes))
  return file
}

async function restore(env, file, encrypted = true) {
  const index = env.ports.BackupIndexedFile
  const ref = await index.readIndexedBackupReference(file)
  const opened = await index.readIndexedBackupPreview(ref, encrypted ? passphrase : undefined)
  return encrypted ? env.service.importDecrypted(opened.reference) : env.service.import(opened.reference)
}

function tableSnapshot(env, local = false, selected = policy.backedUpTables) {
  const tables = {}
  for (const table of selected) {
    const fields = tableInfo(env.db, table)
    const pk = fields.filter(f => f.pk).sort((a, b) => a.pk - b.pk).map(f => f.name)
    const columns = local ? fields.map(f => f.name) : policy.backedUpTableColumns[table].split(' ')
    const cursor = env.db.querySqlSync('SELECT ' + columns.join() + ' FROM ' + table +
      ' ORDER BY ' + (pk.length ? pk : columns).join())
    const rows = tables[table] = []
    try {
      while (cursor.goToNextRow()) {
        const row = {}
        for (const [i, name] of columns.entries()) {
          let value = cursor.getValue(i)
          // Restore chooses a new attachment directory and file name.
          if (!local && value && name.endsWith('cover_uri') && value.startsWith('file://')) {
            const file = new URL(value)
            assert.ok(file.pathname.startsWith(env.context.filesDir + '/comic-custom-covers/'))
            value = sha256(fs.readFileSync(file))
          }
          row[name] = value
        }
        rows.push(row)
      }
    } finally { cursor.close() }
  }
  return tables
}

async function canonicalDeviceSnapshot(env) {
  const { context, ports, entry, settings, jar } = env
  const application = await settings.backup.exportApplicationSettings(context)
  const reader = await env.reader.load()
  const tracker = new ports.TrackerModels.TrackerPreferencesStore(context)
  const prefs = await tracker.load()
  const configuration = await env.server.exportConfiguration()
  const remote = await env.server.exportBackupCredentials()
  // Suwayomi intentionally keeps the target UUID when the endpoint matches.
  const identities = JSON.parse(configuration.endpointIdentities)
  const identity = identities.find(row => row.kind === 'suwayomi')
  const server = JSON.parse(configuration.suwayomiServer)
  assert.equal(server.id, identity.id)
  assert.equal(remote.suwayomi.server.id, identity.id)
  assert.equal(remote.suwayomi.credential.serverId, identity.id)
  remote.suwayomi.credential.serverId = remote.suwayomi.server.id = server.id = identity.id = identity.endpointKey
  configuration.endpointIdentities = identities
  configuration.suwayomiServer = server
  const llm = await env.Store.load(context, true)
  // Revision is a local optimistic concurrency counter, incremented on each write.
  delete llm.revision
  const privateValues = []
  for (const webToken of [false, true]) {
    privateValues.push(await ports.SourcePrivateSessionHost.SourcePrivateSessionHost.readBackupValue(
      entry.sourceId, entry.sessionStorageIdentity, webToken))
  }
  const saved = JSON.parse(fs.readFileSync(path.join(context.filesDir, 'source-runtime/web-sessions.json'), 'utf8'))
  assert.deepStrictEqual(saved.sessions, plain([...ports.SourceWebSessionStore.appSourceWebSessionStore.persisted.values()]))
  const grants = saved.sessions.map(row => {
    assert.equal(row.packageIdentity, entry.sessionStorageIdentity)
    return { ...row, packageIdentity: sha256(entry.wasmBytes) }
  })
  const cookies = [...jar.slots.values()].filter(c => !c.parent).sort((a, b) =>
    (a.domain + a.path + a.name).localeCompare(b.domain + b.path + b.name))
  const ai = await env.sensitive.exportAiConfiguration(context)
  delete ai.translation.revision
  assertParity(plain(ports.TextAiSettings.TextAiSettings.load(context)), plain(ai.textAi))
  assertParity(plain(ports.ChapterOrderSettings.ChapterOrderSettings.load(context)), plain(ai.chapterOrder))
  return plain({
    images: await env.images.exportSnapshot(), tables: tableSnapshot(env), application, reader, configuration,
    choices: { section: settings.stores.get('koma_source_browse_preferences_v1')?.['sourceBrowse.rootSection'],
      miniBar: settings.stores.get('koma_appearance_preferences_v1')?.['appearance.resumeMiniBarMode'],
      autoSyncEnabled: prefs.autoSyncEnabled, updateStrategy: prefs.updateStrategy },
    ai,
    orders: env.orders.exportForBackup(), wasm: sha256(entry.wasmBytes),
    sensitive: { llm, remote, privateValues, grants, cookies, tracker: await tracker.exportBackupCredentials(),
      webdav: await ports.DeviceSyncRuntime.appDeviceSync.exportBackupCredentials(context) },
  })
}

// Do not print entire credential snapshots, including on a failing CI job.
function assertParity(actual, expected) {
  function firstDifference(a, b, path) {
    if (a && b && typeof a === 'object' && typeof b === 'object') {
      for (const k of new Set([...Object.keys(a), ...Object.keys(b)])) {
        if (!isDeepStrictEqual(a[k], b[k])) return firstDifference(a[k], b[k], path + '.' + k)
      }
    }
    return path
  }
  try { assert.deepStrictEqual(actual, expected) } catch {
    throw Error('Backup parity mismatch at ' + firstDifference(actual, expected, 'device'))
  }
}

function assertPlaintextSafe(document) {
  function visit(value, key = '') {
    if (key === 'sensitiveData' || (value && /^(?:.*(?:apiKey|password|accessToken|refreshToken|basicToken|oauth|codexTokens|koharuToken|accountIdentityHash)|token|secret|cookie|cookies|authorization|sourceWebSessions|sourceCredentials)$/i.test(key))) {
      throw Error('Plaintext credential field: ' + key)
    }
    if (value && typeof value === 'object') {
      for (const [name, child] of Object.entries(value)) visit(child, name)
    } else if (typeof value === 'string') {
      if (/secret-|Bearer\s|sid=|[a-z][\w+.-]*:\/\/[^\s/?#]*@|[?&](?:api_?key|token|password)=|\beyJ[\w-]+\.[\w-]+\.[\w-]+/i.test(value)) {
        throw Error('Plaintext credential value in ' + key)
      }
      if (/^\s*[\[{]/.test(value)) {
        let nested
        try { nested = JSON.parse(value) } catch { return }
        visit(nested)
      }
    }
  }
  visit(document)
}

async function readDocument(env, file, encrypted) {
  const index = env.ports.BackupIndexedFile
  const ref = await index.readIndexedBackupReference(file)
  assert.equal(ref.header.encrypted, encrypted)
  const { reference } = await index.readIndexedBackupPreview(ref, encrypted ? passphrase : undefined)
  return env.ports.BackupDocumentJson.parseBackupDocumentJson(await index.readIndexedBackupDocument(reference))
}

function checkBookmarkExport(document) {
  assert.equal(document.pageBookmarks.length, 2)
  for (const mark of document.pageBookmarks) {
    assert.equal(mark.privateWork === true, mark.id.startsWith('archive-'))
    assert.equal(mark.thumbPath, undefined)
  }
}

function checkRestoredBookmarks(env) {
  // private_pending is rebuilt from privateWork and the destination's shelf membership.
  const [archive, web] = tableSnapshot(env, true, ['reader_page_bookmarks']).reader_page_bookmarks
  assert.equal(archive.private_pending, 1)
  assert.equal(web.private_pending, 0)
  assert.equal(web.thumb_path, null)
}

function checkSource(snapshot, encrypted) {
  const { tables, sensitive, ai, orders } = snapshot
  checkBookmarkExport(encrypted)
  const saved = encrypted.sourceSettings.fixture
  assert.deepEqual(saved.priority, ['p1:-later', 'p1:+unknown'])
  assert.deepEqual(saved.headers, ['k1:accept=text/plain'])
  assert.deepEqual(saved.future, ['x', 'y'])
  assert.equal(saved.legacy, 'one,,two')
  assert.equal(saved.unsafe, undefined)
  assert.equal(saved.signatureLink, undefined)
  assert.equal(policy.sourceSettings.observations, 'legacy-only')
  assert.ok(encrypted.sourceSettingObservations.fixture.genres.includes('adventure'))
  assert.equal(tables.work_footprints_local[0].source_id, '')
  assert.equal(tables.work_footprints_local[0].shareable, 0)
  assert.ok(encrypted.footprints.some(row => row.sourceId === '' && row.localOnly === true))
  assert.equal(orders.orders[0].orderedIds.length, 2)
  assert.ok(tables.shelf_work_details[0].custom_cover_uri)
  assert.equal(encrypted.customCovers.length, 1)
  assert.equal(encrypted.sourcePackages.length, 1)
  assert.equal(encrypted.sensitiveData.packageIdentities[0].wasmHash, snapshot.wasm)
  assert.equal(sensitive.llm.llmSources.filter(v => v.apiKey && v.selectedRoutes?.length).length, 2)
  assert.ok(sensitive.llm.llmSources.some(v => v.codexTokens))
  assert.equal(ai.textAi.modelId, 'model')
  assert.equal(ai.chapterOrder.modelId, 'model')
  assert.equal(Object.values(sensitive.remote).filter(row => row.credential).length, 5)
  assert.ok(sensitive.webdav.pending.password)
  assert.ok(sensitive.tracker.accounts.some(row => Buffer.byteLength(row.accessToken) > 1024))
  assert.ok(sensitive.tracker.accounts.some(row => row.accessToken && row.accessToken.length < 1024))
  assert.ok(Buffer.byteLength(sensitive.privateValues[0]) > 1024 && sensitive.privateValues[1])
  assert.equal(sensitive.grants.length, 1)
  assert.deepEqual(sensitive.cookies.map(c => c.path).sort(), ['/', '/login'])
  assert.ok(encrypted.sensitiveData.sourceCredentials.some(row => row.webToken === true))
  assert.equal(encrypted.sensitiveData.sourceWebSessions.length, 2)
  assert.ok(encrypted.sensitiveData.sourceWebSessions.some(s => /^sid=[^;]+; sid=[^;]+; $/.test(s.cookie)))
}

async function sameDeviceSnapshot(env) {
  // Check local-only columns, inherited browser slots and WebDAV references
  // on abort too. None of these may be changed by a failed import.
  return plain({ state: await canonicalDeviceSnapshot(env), tables: tableSnapshot(env, true),
    sync: env.sync, jar: [...env.jar.slots].sort(([a], [b]) => a.localeCompare(b)), configuration: await env.server.exportConfiguration() })
}

function assertRollback(actual, expected) {
  assertParity(actual, expected)
  assert.ok(JSON.stringify(actual) === JSON.stringify(expected), 'Rollback changed canonical bytes')
}

async function rollbackMatrix(env, file) {
  const { asset, jar, ports, logs } = env
  const before = await sameDeviceSnapshot(env)
  const trackerKeys = () => [...env.secrets.keys()].filter(key => key.startsWith('koma.tracker.')).sort()
  const originalTrackerKeys = trackerKeys()
  const cases = [
    ['translation', 'koma.reader.translation.', 401, 'code_401'],
    ['remote_servers', 'koma.remote-server.', 401, 'code_401'],
    ['webdav_connections', 'koma.device-sync.', 401, 'code_401'],
    ['tracker', 'koma.tracker.', 401, 'code_401'],
    ['source_credentials', 'koma.source.private.', 401, 'private_restore_failed'],
    ['source_web_sessions', null, 17100005, 'code_17100005'],
    ['tracker', 'koma.tracker.anilist.fixture.access_token', null, 'tracker_credential_write_failed'],
  ]
  for (const [stage, prefix, code, detail] of cases) {
    const { add, update } = asset
    const { configCookieSync } = jar
    let fired = false
    const fail = () => {
      fired = true
      throw Object.assign(Error('Bearer secret-unsafe https://user:password@example.invalid sid=secret'), { code })
    }
    function intercept(operation) {
      return async (attrs, ...args) => {
        const key = Buffer.from(attrs.get('ALIAS')).toString()
        if (!fired && (code ? key.startsWith(prefix) : key === prefix)) {
          // Reintroduce the old group query. The platform shim itself must
          // reject the label, and the restore must surface its real code.
          if (stage === 'tracker' && code) {
            if (operation !== update || !attrs.has('GROUP_ID')) return operation(attrs, ...args)
            fired = true
            return operation(new Map(attrs).set('DATA_LABEL_CRITICAL_1', Buffer.from('legacy')), ...args)
          }
          // Lose the acknowledgement only after publishing the new shard index.
          if (!code) await operation(attrs, ...args)
          fail()
        }
        return operation(attrs, ...args)
      }
    }
    if (prefix) {
      asset.add = intercept(add)
      asset.update = intercept(update)
    } else {
      jar.configCookieSync = (...args) => {
        configCookieSync(...args)
        if (!fired && args[0].endsWith('/login')) fail()
      }
    }
    logs.length = 0
    const message = 'stage=' + stage + ' detail=' + detail
    const summary = 'reason=backup_credential_write_failed ' + message
    try {
      await assert.rejects(restore(env, file), error => {
        assert.equal(error.message, 'backup_credential_write_failed:' + stage + ':' + detail)
        assert.equal(ports.DiagnosticsRedactor.DiagnosticsRedactor.errorSummary(error), summary)
        return true
      })
    } finally {
      Object.assign(asset, { add, update })
      jar.configCookieSync = configCookieSync
    }
    assert.ok(fired, stage)
    assert.deepEqual(logs.filter(row => row.category === 'backup_sensitive' || row.category === 'backup')
      .map(row => [row.event, row.message]), [['restore_failed', message], ['restore_credentials_failed', summary]])
    assertPlaintextSafe(logs)
    assertRollback(await sameDeviceSnapshot(env), before)
    assert.deepEqual(trackerKeys(), originalTrackerKeys)
  }

  // A collision outside the reusable parent must abort before any live writes.
  // Validation precedes the sensitive transaction and has its own error format.
  const io = ports['@kit.CoreFileKit'].fileIo
  const mkdtemp = io.mkdtemp
  logs.length = 0
  io.mkdtemp = async () => { throw Object.assign(Error('secret-attachment'), { code: 13900015 }) }
  try {
    await assert.rejects(restore(env, file), { message: 'backup_content_invalid' })
  } finally { io.mkdtemp = mkdtemp }
  assert.ok(logs.some(row => row.event === 'restore_validation_failed' && row.message.includes('code=13900015')))
  assertPlaintextSafe(logs)
  assertRollback(await sameDeviceSnapshot(env), before)
  console.log('B3 PASS: six credential stages, lost shard-index acknowledgement, attachment collision (8/8)')
}

async function withDevices(work) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-parity-'))
  const devices = []
  async function create() {
    const env = await device(root)
    devices.push(env)
    return env
  }
  try { await work(create) } finally {
    for (const e of devices) e.settings.rdb.close()
    fs.rmSync(root, { recursive: true, force: true })
  }
}

async function matrix(create) {
  const a = await create()
  const coverage = checkColumns(a.db, policy)
  await seed(a, 'A')
  const expected = await canonicalDeviceSnapshot(a)
  const local = tableSnapshot(a, true)
  const [archive, web] = local.reader_page_bookmarks
  assert.equal(archive.entry_path, 'pages/08.jpg')
  assert.match(web.page_url_hash, /^[a-f0-9]{16}$/)
  assert.equal(web.thumb_path, 'page-bookmarks/web-A.jpg')
  const queued = local.offline_download_tasks[0]
  assert.equal(queued.is_automatic, 1)
  assert.ok(queued.request_id)
  const file = await encode(a, true)
  const document = await readDocument(a, file, true)
  assert.deepEqual(document.parts, a.ports.BackupSelection.BACKUP_PARTS)
  checkSource(expected, document)
  console.log('Backup RDB:', coverage, 'populated:', Object.values(expected.tables).filter(rows => rows.length).length)
  const b = await create()
  assert.equal(b.secrets.size, 0)
  assert.equal(b.ports.SourceRuntimeAppRegistry.appSourceRuntimeRegistry.list().length, 0)
  await restore(b, file)
  assertParity(await canonicalDeviceSnapshot(b), expected)
  checkRestoredBookmarks(b)
  assert.equal(b.sync.pendingConfiguration.enabled, false)
  assert.equal(b.sync.active, undefined)
  const task = tableSnapshot(b, true).offline_download_tasks[0]
  assert.equal(task.request_id, null)
  assert.equal(task.is_automatic, null)
  console.log('B0 PASS: empty target, encrypted all parts, disabled WebDAV draft')
  console.log('Queue portability: automatic flag and local request ID do not migrate')

  // A fresh target never enables a sync space. Exercise two distinct WebDAV
  // connections where both endpoints already exist.
  const a2 = await create()
  await seed(a2, 'next', true)
  const file2 = await encode(a2, true)
  const expected2 = await canonicalDeviceSnapshot(a2)
  assert.ok(expected2.sensitive.webdav.active.password)
  await a2.reader.renamePreset('layout-strip', '二次修改')
  await a2.reader.movePreset('layout-strip', 0)
  await a2.reader.saveForBackupRestore({ ...expected2.reader, webtoonWidth: 75 })
  a2.db.executeSync("UPDATE reader_page_bookmarks SET note = '再次编辑' WHERE id = 'web-next'")
  const file3 = await encode(a2, true)
  const expected3 = await canonicalDeviceSnapshot(a2)
  assert.notDeepEqual(expected3.tables.reader_layout_presets, expected2.tables.reader_layout_presets)
  assert.notDeepEqual(expected3.tables.reader_page_bookmarks, expected2.tables.reader_page_bookmarks)
  assert.notEqual(expected3.reader.webtoonWidth, expected2.reader.webtoonWidth)
  const b1 = await create()
  b1.entry.sessionStorageIdentity = 'relocated'
  await seed(b1, 'old', true)
  b1.jar.configCookieSync(b1.origin, 'sid=parent; Domain=.example.invalid; Path=/')
  await restore(b1, file2)
  assertParity(await canonicalDeviceSnapshot(b1), expected2)
  checkRestoredBookmarks(b1)
  const header = b1.jar.fetchCookieSync(b1.origin + '/')
  assert.ok(header.startsWith('sid=parent; sid='))
  assert.equal(b1.entry.sessionStorageIdentity, 'relocated')
  // The first restore left the staging parent. Simulate a stale access
  // result too, so the real EEXIST handler is exercised even with the guard.
  const io = b1.ports['@kit.CoreFileKit'].fileIo
  const access = io.access
  let raced = false
  io.access = async file => {
    if (file.endsWith('/backup-restore-attachments') && await access(file)) {
      raced = true
      return false
    }
    return access(file)
  }
  try { await restore(b1, file3) } finally { io.access = access }
  assert.ok(raced, 'Expected the existing staging directory')
  assertParity(await canonicalDeviceSnapshot(b1), expected3)
  checkRestoredBookmarks(b1)
  assert.equal(b1.jar.fetchCookieSync(b1.origin + '/'), header)
  console.log('B1 PASS: relocated WASM, inherited cookie, two different encrypted restores in one process')

  const b2 = await create()
  // Establish the same private-library login references, then change the
  // local secrets independently. Identical URLs alone do not identify logins.
  await restore(b2, file2)
  await seed(b2, 'old', true, true)
  const before = await canonicalDeviceSnapshot(b2)
  assert.notEqual(before.sensitive.llm.apiKey, expected3.sensitive.llm.apiKey)
  const json = JSON.parse(await a2.service.export(a2.parts))
  const plaintext = await encode(a2, false)
  for (const doc of [json, await readDocument(a2, plaintext, false)]) {
    assertPlaintextSafe(doc)
    checkBookmarkExport(doc)
  }
  await restore(b2, plaintext, false)
  assertParity(await canonicalDeviceSnapshot(b2), { ...expected3, sensitive: before.sensitive })
  checkRestoredBookmarks(b2)
  console.log('B2 PASS: plain JSON and indexed file, local credentials preserved')

  const b3 = await create()
  await seed(b3, 'old', true)
  b3.jar.configCookieSync(b3.origin, 'sid=parent; Domain=.example.invalid; Path=/')
  await rollbackMatrix(b3, file2)
}

module.exports = { assertParity, assertPlaintextSafe, canonicalDeviceSnapshot, withDevices, seed, encode, restore }
if (require.main === module) withDevices(matrix).catch(error => { console.error(error); process.exitCode = 1 })
