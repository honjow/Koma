#!/usr/bin/env node
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import crypto from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'

const CONNECT_API_BASE = 'https://connect-api.cloud.huawei.com'

function parseArgs(argv) {
  const opts = {
    project: process.cwd(),
    file: '',
    appId: '',
    projectId: '',
    packageName: '',
    appVersion: '',
    versionCode: '',
    noVersionCode: false,
    flatten: true,
    dryRun: false,
    replayNotify: '',
    exportFlat: '',
  }
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i]
    if (arg === '--project') opts.project = path.resolve(argv[++i])
    else if (arg === '--file') opts.file = path.resolve(argv[++i])
    else if (arg === '--app-id') opts.appId = argv[++i]
    else if (arg === '--project-id') opts.projectId = argv[++i]
    else if (arg === '--package-name') opts.packageName = argv[++i]
    else if (arg === '--app-version') opts.appVersion = argv[++i]
    else if (arg === '--version-code') opts.versionCode = argv[++i]
    else if (arg === '--no-version-code') opts.noVersionCode = true
    else if (arg === '--no-flatten') opts.flatten = false
    else if (arg === '--dry-run') opts.dryRun = true
    else if (arg === '--replay-notify') opts.replayNotify = path.resolve(argv[++i])
    else if (arg === '--export-flat') opts.exportFlat = path.resolve(argv[++i])
    else if (arg === '--help' || arg === '-h') {
      console.log(`Usage: node scripts/upload_agc_symbols.mjs [options]
  --project <dir>         HarmonyOS project root (default: cwd)
  --file <path>           Symbol file path (default: <project>/build/outputs/release/symbol/release/app-symbol.zip)
  --app-id <id>           AGC App ID (fallback: AGC_APP_ID in .env)
  --project-id <id>       AGC Project ID (fallback: AGC_PROJECT_ID in .env)
  --package-name <name>   Bundle name (fallback: AppScope/app.json5 app.bundleName)
  --app-version <ver>     App version name (fallback: AppScope/app.json5 app.versionName)
  --version-code <code>   App version code (fallback: AppScope/app.json5 app.versionCode)
  --no-version-code       Omit versionCode / x-version-code
  --no-flatten            Do not flatten zip directory layout
  --export-flat <path>    Export deterministic flattened zip to <path> without network calls
  --replay-notify <json>  Replay upload-notify from saved non-secret payload (does not call upload-url)
  --dry-run               Validate config, zip contents, SHA-256, and OAuth2 token without calling APMS`)
      process.exit(0)
    } else {
      throw new Error(`Unknown option: ${arg}`)
    }
  }
  return opts
}

function loadEnv(envPath) {
  const result = {}
  if (!fs.existsSync(envPath)) return result
  let text = fs.readFileSync(envPath, 'utf8')
  if (text.charCodeAt(0) === 0xFEFF) text = text.slice(1)
  for (const line of text.split(/\r?\n/)) {
    const trimmed = line.trim()
    if (!trimmed || trimmed.startsWith('#')) continue
    const match = trimmed.match(/^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/)
    if (!match) continue
    let val = match[2].trim()
    if ((val.startsWith('"') && val.endsWith('"')) || (val.startsWith("'") && val.endsWith("'"))) {
      val = val.slice(1, -1)
    }
    result[match[1]] = val
  }
  return result
}

function readJson5(filePath) {
  let raw = fs.readFileSync(filePath, 'utf8')
  if (raw.charCodeAt(0) === 0xFEFF) raw = raw.slice(1)
  // Strip line/block comments and trailing commas safely for HarmonyOS app.json5.
  raw = raw.replace(/\/\*[\s\S]*?\*\//g, '')
    .replace(/^\s*\/\/.*$/gm, '')
    .replace(/,\s*([}\]])/g, '$1')
  return JSON.parse(raw)
}

function flattenZip(sourceZip) {
  const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'koma-agc-symbols-'))
  const extractDir = path.join(tmpRoot, 'extracted')
  const outZip = path.join(tmpRoot, path.basename(sourceZip))
  fs.mkdirSync(extractDir, { recursive: true })
  try {
    execFileSync('unzip', ['-o', '-q', sourceZip, '-d', extractDir], { stdio: ['ignore', 'ignore', 'pipe'] })
    const collected = []
    const seen = new Set()
    const walk = (dir) => {
      for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
        const full = path.join(dir, entry.name)
        if (entry.isDirectory()) {
          walk(full)
        } else if (entry.isFile()) {
          if (seen.has(entry.name)) {
            throw new Error(`Duplicate basename while flattening zip: ${entry.name}`)
          }
          seen.add(entry.name)
          collected.push(full)
        }
      }
    }
    walk(extractDir)
    if (collected.length === 0) {
      throw new Error('Symbol archive contains no files')
    }
    collected.sort((a, b) => path.basename(a).localeCompare(path.basename(b)))
    const fixedTime = new Date('2020-01-01T00:00:00Z')
    for (const full of collected) {
      fs.utimesSync(full, fixedTime, fixedTime)
    }
    execFileSync('zip', ['-j', '-X', '-q', outZip, ...collected], { stdio: ['ignore', 'ignore', 'pipe'] })
    return { tmpRoot, filePath: outZip, files: collected.map((f) => path.basename(f)) }
  } catch (err) {
    fs.rmSync(tmpRoot, { recursive: true, force: true })
    throw err
  }
}

async function getAccessToken(clientId, clientSecret) {
  const res = await fetch(`${CONNECT_API_BASE}/api/oauth2/v1/token`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      grant_type: 'client_credentials',
      client_id: clientId,
      client_secret: clientSecret,
    }),
    redirect: 'manual',
  })
  const data = await res.json().catch(() => ({}))
  if (!res.ok || !data.access_token) {
    throw new Error(`OAuth2 token request failed: HTTP ${res.status} ${JSON.stringify(data.ret || data.error_description || data.error || {})}`)
  }
  return { token: data.access_token, expiresIn: data.expires_in ?? null }
}

function getHeaderCI(headers, name) {
  if (!headers) return undefined
  const lower = name.toLowerCase()
  for (const [k, v] of Object.entries(headers)) {
    if (k.toLowerCase() === lower) return v
  }
  return undefined
}

export function safeErrorHeaders(res) {
  const out = {}
  for (const [k, v] of res.headers.entries()) {
    if (/authorization|token|secret|cookie|set-cookie|password|signature|key/i.test(k)) continue
    out[k] = v.length > 300 ? v.slice(0, 300) + '…' : v
  }
  return out
}

function sanitizeJson(data) {
  if (!data || typeof data !== 'object') return data
  const copy = {}
  for (const [k, v] of Object.entries(data)) {
    if (/token|secret|authorization|password|signature|key/i.test(k)) continue
    copy[k] = v
  }
  return copy
}

async function main() {
  const opts = parseArgs(process.argv.slice(2))
  if (opts.exportFlat) {
    const sourceFile = opts.file || path.join(opts.project, 'build', 'outputs', 'release', 'symbol', 'release', 'app-symbol.zip')
    if (!fs.existsSync(sourceFile)) {
      throw new Error(`Symbol file not found: ${sourceFile}`)
    }
    let tmpRoot = null
    try {
      let uploadPath = sourceFile
      let flatFiles = [path.basename(sourceFile)]
      if (opts.flatten && sourceFile.toLowerCase().endsWith('.zip')) {
        const flattened = flattenZip(sourceFile)
        tmpRoot = flattened.tmpRoot
        uploadPath = flattened.filePath
        flatFiles = flattened.files
      }
      fs.mkdirSync(path.dirname(opts.exportFlat), { recursive: true })
      fs.copyFileSync(uploadPath, opts.exportFlat)
      const fileBuffer = fs.readFileSync(opts.exportFlat)
      const fileSha256 = crypto.createHash('sha256').update(fileBuffer).digest('hex')
      console.log(JSON.stringify({
        ok: true,
        exported: opts.exportFlat,
        fileName: path.basename(opts.exportFlat),
        fileSize: fileBuffer.length,
        fileSha256,
        fileCount: flatFiles.length,
        files: flatFiles,
      }, null, 2))
    } finally {
      if (tmpRoot) fs.rmSync(tmpRoot, { recursive: true, force: true })
    }
    return
  }

  const env = loadEnv(path.join(opts.project, '.env'))
  const clientId = env.AGC_APMS_CLIENT_ID || process.env.AGC_APMS_CLIENT_ID || env.AGC_CLIENT_ID || process.env.AGC_CLIENT_ID || ''
  const clientSecret = env.AGC_APMS_CLIENT_SECRET || process.env.AGC_APMS_CLIENT_SECRET || env.AGC_CLIENT_SECRET || process.env.AGC_CLIENT_SECRET || ''
  if (!clientId || !clientSecret) {
    throw new Error('Missing AGC_APMS_CLIENT_ID / AGC_APMS_CLIENT_SECRET (or AGC_CLIENT_ID / AGC_CLIENT_SECRET) in .env or env')
  }

  const appJsonPath = path.join(opts.project, 'AppScope', 'app.json5')
  const appMeta = fs.existsSync(appJsonPath) ? readJson5(appJsonPath)?.app || {} : {}
  const appId = opts.appId || env.AGC_APP_ID || process.env.AGC_APP_ID || ''
  const projectId = opts.projectId || env.AGC_PROJECT_ID || process.env.AGC_PROJECT_ID || ''
  const packageName = opts.packageName || appMeta.bundleName || ''
  const appVersion = opts.appVersion || appMeta.versionName || ''
  const versionCode = opts.noVersionCode ? '' : (opts.versionCode || (appMeta.versionCode !== undefined ? String(appMeta.versionCode) : ''))

  if (!appId || !projectId || !packageName || (!opts.replayNotify && !appVersion)) {
    throw new Error(`Missing required metadata: appId=${Boolean(appId)} projectId=${Boolean(projectId)} packageName=${Boolean(packageName)} appVersion=${Boolean(appVersion)}`)
  }

  const sendNotify = async (commonHeaders, savedPayload, stateFilePath) => {
    const notifyHeaders = {
      ...commonHeaders,
      ...savedPayload.notifyMetaHeaders,
    }
    const notifyRes = await fetch(`${CONNECT_API_BASE}/api/apm/apm/openapi/v2/mapping/upload-notify/`, {
      method: 'POST',
      headers: notifyHeaders,
      body: JSON.stringify({ parts: savedPayload.parts }),
      redirect: 'manual',
    })
    const notifyText = await notifyRes.text()
    let notifyJson = null
    try { notifyJson = JSON.parse(notifyText) } catch {}
    if (!notifyRes.ok || !notifyJson || notifyJson.reason !== 'success') {
      throw new Error(`upload-notify failed: HTTP ${notifyRes.status} headers=${JSON.stringify(safeErrorHeaders(notifyRes))} state=${stateFilePath} body=${JSON.stringify(notifyJson ? sanitizeJson(notifyJson) : notifyText.slice(0, 400))}`)
    }
    fs.rmSync(stateFilePath, { force: true })
    console.log(JSON.stringify({
      ok: true,
      appVersion: savedPayload.appVersion,
      versionCode: savedPayload.versionCode || null,
      fileName: savedPayload.fileName,
      fileSize: savedPayload.fileSize,
      fileSha256: savedPayload.fileSha256,
      partCount: savedPayload.partCount,
      objectId: savedPayload.objectId,
      recordId: notifyJson.data?.recordId ?? null,
      files: savedPayload.files,
    }, null, 2))
  }

  if (opts.replayNotify) {
    const savedPayload = JSON.parse(fs.readFileSync(opts.replayNotify, 'utf8'))
    const { token } = await getAccessToken(clientId, clientSecret)
    const commonHeaders = {
      Authorization: `Bearer ${token}`,
      client_id: clientId,
      productId: projectId,
      'x-app-id': appId,
      'x-package-name': packageName,
      'Content-Type': 'application/json',
    }
    // Always backfill x-file-sha256 / x-file-size from saved metadata if missing.
    savedPayload.notifyMetaHeaders = {
      ...savedPayload.notifyMetaHeaders,
      'x-file-sha256': savedPayload.fileSha256,
      'x-file-size': String(savedPayload.fileSize),
    }
    await sendNotify(commonHeaders, savedPayload, opts.replayNotify)
    return
  }

  const sourceFile = opts.file || path.join(opts.project, 'build', 'outputs', 'release', 'symbol', 'release', 'app-symbol.zip')
  if (!fs.existsSync(sourceFile)) {
    throw new Error(`Symbol file not found: ${sourceFile}`)
  }

  let tmpRoot = null
  let uploadPath = sourceFile
  let flatFiles = [path.basename(sourceFile)]
  try {
    if (opts.flatten && sourceFile.toLowerCase().endsWith('.zip')) {
      const flattened = flattenZip(sourceFile)
      tmpRoot = flattened.tmpRoot
      uploadPath = flattened.filePath
      flatFiles = flattened.files
    }

    const fileName = path.basename(uploadPath)
    const fileBuffer = fs.readFileSync(uploadPath)
    const fileSize = fileBuffer.length
    const fileSha256 = crypto.createHash('sha256').update(fileBuffer).digest('hex')

    const { token, expiresIn } = await getAccessToken(clientId, clientSecret)

    if (opts.dryRun) {
      console.log(JSON.stringify({
        ok: true,
        dryRun: true,
        appId,
        projectId,
        packageName,
        appVersion,
        versionCode: versionCode || null,
        fileName,
        fileSize,
        fileSha256,
        flattened: opts.flatten && sourceFile.toLowerCase().endsWith('.zip'),
        fileCount: flatFiles.length,
        files: flatFiles,
        tokenOk: true,
        tokenExpiresIn: expiresIn,
      }, null, 2))
      return
    }

    const commonHeaders = {
      Authorization: `Bearer ${token}`,
      client_id: clientId,
      productId: projectId,
      'x-app-id': appId,
      'x-package-name': packageName,
      'Content-Type': 'application/json',
    }

    const urlBody = { appVersion, fileName, fileSize, fileSha256 }
    if (versionCode) urlBody.versionCode = versionCode

    const urlRes = await fetch(`${CONNECT_API_BASE}/api/apm/apm/openapi/v2/mapping/upload-url/`, {
      method: 'POST',
      headers: commonHeaders,
      body: JSON.stringify(urlBody),
      redirect: 'manual',
    })
    const urlText = await urlRes.text()
    let urlJson = null
    try { urlJson = JSON.parse(urlText) } catch {}
    if (!urlRes.ok || !urlJson || urlJson.reason !== 'success') {
      throw new Error(`upload-url failed: HTTP ${urlRes.status} headers=${JSON.stringify(safeErrorHeaders(urlRes))} body=${JSON.stringify(urlJson ? sanitizeJson({ reason: urlJson.reason, message: urlJson.message, ret: urlJson.ret, code: urlJson.code }) : urlText.slice(0, 400))}`)
    }

    const partMap = urlJson.data || {}
    const partKeys = Object.keys(partMap).sort((a, b) => Number(a) - Number(b))
    if (partKeys.length === 0) {
      throw new Error('upload-url returned empty part map')
    }

    const singleDirect = urlJson.uploadId === 'no multipart upload' || partKeys.length === 1 && !partMap[partKeys[0]].partSize
    let offset = 0
    const partsResult = {}
    let uploadDate = ''

    for (const partKey of partKeys) {
      const part = partMap[partKey]
      if (!uploadDate) {
        uploadDate = getHeaderCI(part.headers, 'x-amz-date') || new Date().toISOString().replace(/[-:]/g, '').replace(/\.\d+Z$/, 'Z')
      }
      const chunkLength = singleDirect ? (fileSize - offset) : Number(part.partSize)
      if (!Number.isFinite(chunkLength) || chunkLength <= 0 || offset + chunkLength > fileSize) {
        throw new Error(`Invalid part size for part ${partKey}: partSize=${part.partSize}, offset=${offset}, fileSize=${fileSize}`)
      }
      const chunk = fileBuffer.subarray(offset, offset + chunkLength)
      offset += chunkLength

      const putHeaders = {}
      for (const [k, v] of Object.entries(part.headers || {})) {
        if (k.toLowerCase() === 'host' || k.toLowerCase() === 'connection') continue
        putHeaders[k] = v
      }
      putHeaders['Content-Length'] = String(chunk.length)

      const putRes = await fetch(part.url, {
        method: part.method || 'PUT',
        headers: putHeaders,
        body: chunk,
        redirect: 'manual',
      })
      if (!putRes.ok) {
        const errBody = await putRes.text().catch(() => '')
        throw new Error(`OBS PUT part ${partKey} failed: HTTP ${putRes.status} body=${errBody.slice(0, 400)}`)
      }
      const rawEtag = putRes.headers.get('etag') || ''
      const etag = rawEtag.replace(/^"|"$/g, '')
      const generation = putRes.headers.get('x-goog-generation') || ''
      partsResult[partKey] = {
        part_object_id: part.partObjectId ?? part.part_object_id ?? '',
        etag,
        'x-google-generation': generation,
      }
    }

    if (offset !== fileSize) {
      throw new Error(`Part upload byte mismatch: uploaded=${offset}, fileSize=${fileSize}`)
    }

    const notifyMetaHeaders = {
      'x-object-id': urlJson.objectId,
      'x-app-version': appVersion,
      'x-file-name': fileName,
      'x-file-size': String(fileSize),
      'x-file-sha256': fileSha256,
      'x-upload-date': uploadDate,
      'x-upload-request-sha256': fileSha256,
      'x-upload-id': urlJson.uploadId || 'no multipart upload',
      'x-upload-parts-headers': urlJson.uploadPartsHeaders ?? '',
    }
    if (versionCode) notifyMetaHeaders['x-version-code'] = versionCode

    const stateFilePath = path.join(os.tmpdir(), 'agc-symbols-last-notify.json')
    const savedPayload = {
      appVersion,
      versionCode: versionCode || null,
      fileName,
      fileSize,
      fileSha256,
      partCount: partKeys.length,
      objectId: urlJson.objectId,
      files: flatFiles,
      notifyMetaHeaders,
      parts: partsResult,
    }
    fs.writeFileSync(stateFilePath, JSON.stringify(savedPayload, null, 2), { encoding: 'utf8', mode: 0o600 })
    await sendNotify(commonHeaders, savedPayload, stateFilePath)
  } finally {
    if (tmpRoot) fs.rmSync(tmpRoot, { recursive: true, force: true })
  }
}

if (path.resolve(process.argv[1] || '') === fileURLToPath(import.meta.url)) {
  main().catch((err) => {
    console.error(String(err?.message || err))
    process.exit(1)
  })
}
