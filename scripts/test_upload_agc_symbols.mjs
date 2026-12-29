import assert from 'node:assert/strict'
import { execFileSync, spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import test from 'node:test'
import { fileURLToPath } from 'node:url'
import { safeErrorHeaders } from './upload_agc_symbols.mjs'

const cli = fileURLToPath(new URL('./upload_agc_symbols.mjs', import.meta.url))

function project(t) {
  const cwd = fs.mkdtempSync(path.join(os.tmpdir(), 'agc-symbols-test-'))
  t.after(() => fs.rmSync(cwd, { recursive: true, force: true }))
  // Never inherit AGC credentials or Node preloads. Disable the CLI's only network API.
  const env = { PATH: process.env.PATH, TMPDIR: cwd, TZ: 'UTC' }
  function run(...args) {
    return spawnSync(process.execPath, ['--no-experimental-fetch', cli, ...args],
      { cwd, env, encoding: 'utf8' })
  }
  function archive(...names) {
    for (const name of names) {
      const file = path.join(cwd, name)
      fs.mkdirSync(path.dirname(file), { recursive: true })
      fs.writeFileSync(file, name)
    }
    execFileSync('zip', ['-q', 'input.zip', ...names], { cwd, env })
  }
  return { cwd, run, archive }
}

test('--export-flat produces a reproducible root-only ZIP', (t) => {
  const { cwd, run, archive } = project(t)
  const files = ['entry/entry-sourceMaps.map', 'entry/arm64-v8a/liba.so']
  archive(...files)
  const outputs = ['first.zip', 'second.zip'].map(name => {
    const result = run('--file', 'input.zip', '--export-flat', name)
    assert.equal(result.status, 0, result.stderr)
    const bytes = fs.readFileSync(path.join(cwd, name))
    const sha256 = createHash('sha256').update(bytes).digest('hex')
    assert.equal(JSON.parse(result.stdout).fileSha256, sha256)
    const entries = execFileSync('unzip', ['-Z1', name], { cwd, encoding: 'utf8' })
    assert.deepEqual(entries.trim().split('\n'), files.map(file => path.basename(file)))
    for (const file of files) {
      assert.equal(execFileSync('unzip', ['-p', name, path.basename(file)], { cwd, encoding: 'utf8' }), file)
    }
    return { bytes, sha256 }
  })
  assert.deepEqual(outputs[0], outputs[1])
})

test('--export-flat refuses duplicate basenames without creating an output', (t) => {
  const { cwd, run, archive } = project(t)
  archive('entry/arm64-v8a/liba.so', 'other/liba.so')
  const result = run('--file', 'input.zip', '--export-flat', 'flat.zip')
  assert.equal(result.status, 1)
  assert.match(result.stderr, /Duplicate basename while flattening zip: liba\.so/)
  assert.equal(fs.existsSync(path.join(cwd, 'flat.zip')), false)
})

test('gateway diagnostics retain ordinary headers, redact secrets and limit values', () => {
  const gateway = {
    date: 'Wed, 01 Jan 2020 00:00:00 GMT',
    'retry-after': '60',
    'x-hw-flowcontrol': 'limited',
  }
  const headers = new Map(Object.entries(gateway))
  for (const key of ['Authorization', 'set-cookie', 'x-api-key', 'X-Auth-Token', 'client-secret',
    'cookie', 'proxy-authorization', 'x-password', 'x-signature']) {
    headers.set(key, 'redacted')
  }
  headers.set('x-detail', 'a'.repeat(301))
  assert.deepEqual(safeErrorHeaders({ headers }), { ...gateway, 'x-detail': 'a'.repeat(300) + '…' })
})

test('missing client credentials report names without printing any configured values', (t) => {
  const { cwd, run } = project(t)
  for (const key of ['AGC_APMS_CLIENT_ID', 'AGC_APMS_CLIENT_SECRET']) {
    fs.writeFileSync(path.join(cwd, '.env'), key + '=fixture-only\nAGC_APP_ID=fixture-app\n')
    const result = run('--dry-run')
    assert.equal(result.status, 1)
    assert.match(result.stderr, /Missing AGC_APMS_CLIENT_ID \/ AGC_APMS_CLIENT_SECRET/)
    assert.doesNotMatch(result.stdout + result.stderr, /fixture-only|fixture-app/)
  }
})
