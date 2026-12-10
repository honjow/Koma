const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ??
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const clock = { now: 0, timers: [] }
const kit = { systemDateTime: {
  TimeType: { STARTUP: 0 }, getUptime: () => clock.now,
} }
function load(file, imports) {
  const source = fs.readFileSync(path.resolve(__dirname, '../entry/src/main/ets', file), 'utf8')
  const code = ts.transpileModule(source, { compilerOptions: { target: ts.ScriptTarget.ES2020,
    module: ts.ModuleKind.CommonJS } }).outputText
  const exports = {}
  new Function('exports', 'require', 'setTimeout', code)(exports, name => imports[name] ?? kit,
    (callback, delay) => { clock.timers.push({ callback, delay }) })
  return exports
}
const scroll = load('state/RootScrollActivity.ets', {})
const moduleExports = load('deviceSync/DeviceSyncMetrics.ets', { '../state/RootScrollActivity': scroll })

test('sync slices leave a frame during reader motion and recheck cancellation when resuming', async () => {
  let cancelled = false
  const budget = new moduleExports.DeviceSyncSliceBudget(() => {
    if (cancelled) throw new Error('sync_cancelled')
  })
  try {
    clock.now = 2
    assert.equal(budget.yieldIfNeeded(), undefined)
    moduleExports.setDeviceSyncReaderMoving(true)
    const resume = budget.yieldIfNeeded()
    const timer = clock.timers.shift()
    assert.ok(timer.delay >= 1000 / 120)
    clock.now += timer.delay
    timer.callback()
    await resume
    assert.equal(budget.motionYields, 1)
    assert.equal(budget.yieldIfNeeded(), undefined)

    moduleExports.setDeviceSyncReaderMoving(false)
    clock.now += 4
    const cancelledResume = budget.yieldIfNeeded()
    const idleTimer = clock.timers.shift()
    // The status journal can otherwise run consecutive zero-delay timers
    // before the native event loop gets to the first touch.
    assert.ok(idleTimer.delay > 0)
    cancelled = true
    idleTimer.callback()
    await assert.rejects(cancelledResume, /sync_cancelled/)
  } finally {
    moduleExports.setDeviceSyncReaderMoving(false)
  }
})

test('root-list scrolls give sync the same frame pause as reader motion and expire after scrolling', async () => {
  clock.now = 1000
  const budget = new moduleExports.DeviceSyncSliceBudget(() => {})
  clock.now += 2
  scroll.noteRootScroll()
  const resume = budget.yieldIfNeeded()
  const scrollTimer = clock.timers.shift()
  assert.ok(scrollTimer.delay >= 1000 / 120)
  clock.now += scrollTimer.delay
  scrollTimer.callback()
  await resume
  assert.equal(budget.motionYields, 1)

  clock.now += 300
  const idle = budget.yieldIfNeeded()
  const idleTimer = clock.timers.shift()
  assert.ok(idleTimer.delay > 0 && idleTimer.delay < scrollTimer.delay)
  idleTimer.callback()
  await idle
  assert.equal(budget.motionYields, 1)
})

test('round metrics distinguish attempts, retries, success and overlapping elapsed time', () => {
  const metrics = new moduleExports.DeviceSyncMetrics(100)
  metrics.record('GET', 'v3', 0, 20, false)
  metrics.record('GET', 'v3', 200, 30, true)
  metrics.record('PROPFIND', 'v4', 207, 40, false)
  const first = metrics.snapshot(150)
  assert.equal(first.wallMs, 50)
  assert.deepEqual(first.requests[0], { method: 'GET', namespace: 'v3', attempts: 2,
    successful: 1, retries: 1, elapsedMs: 50, maxMs: 30 })
  assert.equal(first.requests[1].successful, 1)
  first.requests[0].attempts = 99
  assert.equal(metrics.snapshot(151).requests[0].attempts, 2)
})

test('only fixed labels are recorded and invalid durations do not pollute totals', () => {
  const metrics = new moduleExports.DeviceSyncMetrics(5)
  metrics.record('https://private.invalid/a', 'v3', 200, 10, false)
  metrics.record('GET', 'book-title', 200, 10, false)
  metrics.record('GET', 'v1', 404, NaN, false)
  metrics.record('GET', 'v1', 500, -1, true)
  const result = metrics.snapshot(4)
  assert.equal(result.wallMs, 0)
  assert.deepEqual(result.requests, [{ method: 'GET', namespace: 'v1', attempts: 2,
    successful: 0, retries: 1, elapsedMs: 0, maxMs: 0 }])
  assert.doesNotMatch(JSON.stringify(result), /private|book-title/)
})
