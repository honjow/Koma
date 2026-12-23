const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs'), path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

function fixture() {
  const modules = new Map(), states = new Map(), values = new Map()
  let failFlush = false
  let uptimeNs = 1_000_000_000
  const display = { id: 0, rotation: 0, refreshRate: 120 }
  let frameListener
  const preference = {
    has: async key => values.has(key), get: async (key, fallback) => values.get(key) ?? fallback,
    put: async (key, value) => { values.set(key, value) }, delete: async key => { values.delete(key) },
    flush: async () => { if (failFlush) { failFlush = false; throw Error('disk full') } },
  }
  function load(file) {
    if (modules.has(file)) return modules.get(file)
    const exports = {}; modules.set(file, exports)
    const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets', file + '.ets'), 'utf8')
    const js = ts.transpileModule(source, { compilerOptions: {
      target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS, experimentalDecorators: true,
    } }).outputText
    new Function('require', 'exports', 'ObservedV2', 'Trace', 'Curve', js)(name => {
      if (name === '@kit.ArkUI') return {
        FrameCallback: class {},
        curves: { springMotion: (response, damping) => ({ response, damping }) },
        AppStorageV2: { connect(_type, key, factory) {
          if (!states.has(key)) states.set(key, factory())
          return states.get(key)
        } },
        display: { getDisplayByIdSync: () => display },
      }
      if (name === '@kit.ArkData') return { preferences: { getPreferences: async () => preference } }
      if (name === '@kit.MultimodalAwarenessKit') return { motion: {} }
      if (name === '@kit.BasicServicesKit') return { systemDateTime: {
        TimeType: { ACTIVE: 1 }, getUptime: () => uptimeNs,
      } }
      if (name === '@kit.PerformanceAnalysisKit') return { hiTraceMeter: {
        HiTraceOutputLevel: { COMMERCIAL: 1 }, traceByValue() {},
      } }
      if (name === '../diagnostics/DiagnosticLogger') return { DiagnosticLogger: { info() {}, exception() {} } }
      if (name === '../i18n/AppStrings') return { AppStrings: { get: key => key } }
      if (name.startsWith('.')) return load(path.posix.normalize(path.posix.join(path.posix.dirname(file), name)))
      throw Error('Unexpected import ' + name)
    }, exports, () => {}, () => {}, { EaseOut: 'ease-out' })
    return exports
  }
  const appearance = load('state/AppearanceState')
  const state = appearance.connectAppearanceState()
  const Store = load('model/AppearancePreferencesStore').AppearancePreferencesStore
  return { load, state, Store, values, motion: load('state/AppMotion').appMotion, automaticDetailEntryUsesSkeleton: appearance.automaticDetailEntryUsesSkeleton,
    createPerformanceSampler() { return new (load('navigation/MangaDetailEntryPerformance').MangaDetailEntryPerformance)() },
    display,
    mainWindow: {
      getWindowProperties: () => ({ displayId: 0 }),
      on(_event, callback) { frameListener = callback },
      off(_event, callback) { if (frameListener === callback) frameListener = undefined },
    },
    advance(ms) { uptimeNs += ms * 1_000_000 },
    sampleFrame(layoutMs) {
      frameListener?.({ vsyncTimestamp: uptimeNs, layoutMeasureDuration: layoutMs * 1_000_000, inputHandlingDuration: 0 })
    },
    listening() { return frameListener !== undefined },
    context: { filesDir: '/appearance-transition' },
    failNextFlush() { failFlush = true } }
}

test('new results cover a wide first page once, without replay on reuse or background completion', () => {
  const { load } = fixture()
  const entrance = new (load('state/ResultEntrance').ResultEntrance)()
  const frames = []
  const ui = {
    postFrameCallback: frame => frames.push(frame),
    animateTo: (options, change) => { change(); options.onFinish?.() },
  }
  const rows = Array.from({ length: 24 }, (_, i) => ({ key: 'book-' + i, kind: 'manga' }))
  entrance.grid(ui, rows, true)
  assert.ok(rows.every(item => entrance.entering(item.key)))
  frames.shift().onFrame()
  assert.ok(rows.every(item => !entrance.entering(item.key)))
  entrance.grid(ui, rows.slice().reverse(), true)
  entrance.grid(ui, [{ key: 'background', kind: 'manga' }], false)
  assert.equal(entrance.entering('background'), false)
  assert.equal(frames.length, 0)
  entrance.publish(ui, ['background', 'source-A'], true)
  entrance.publish(ui, ['background', 'source-A', 'source-B'], true)
  assert.equal(entrance.entering('background'), false)
  assert.equal(entrance.entering('source-A'), true)
  assert.equal(entrance.entering('source-B'), true)
  assert.equal(frames.length, 1)
  frames.shift().onFrame()
  assert.equal(entrance.entering('source-A'), false)
})

test('a live reorder matches only measured identities and leaves unchanged rows alone', async () => {
  const { load, advance } = fixture()
  const motion = new (load('state/LibraryGridMotion').LibraryGridMotion)()
  const cells = ['a', 'b', 'c', 'd']
  const scroller = { getItemRectInGroup: (group, i) => {
    assert.equal(group, 3)
    if (i < 400 || i >= 404) return { width: 0, height: 0 }
    return { x: i % 2 * 90, y: Math.floor((i - 400) / 2) * 120, width: 80, height: 110 }
  } }
  const read = i => {
    const pose = {}
    motion.item(scroller, i).applyNormalAttribute({
      translate: ({ x, y }) => { pose.x = x; pose.y = y },
      scale: ({ x, y }) => { pose.scale = [x, y] },
      opacity: alpha => { pose.alpha = alpha },
    })
    return pose
  }
  const starts = []
  const inFront = []
  let pending
  const ui = { postFrameCallback: frame => { pending = frame }, animateTo(options, update) {
    if (options.curve) {
      starts.push(cells.map((_, i) => read(i + 400)))
      inFront.push(cells.filter((_, i) => motion.itemZIndex(scroller, i + 400) > 0))
    }
    update()
    options.onFinish?.()
  } }
  const view = { scroller, itemCount: 8000, listGroup: () => 3, motion: 'staggered',
    comicIdAt: i => cells[i - 400] }
  motion.reorder(ui, view, 400, () => { cells.splice(0, 4, 'far', 'a', 'c', 'b'); return 8000 })
  pending.onFrame()
  const rest = { x: 0, y: 0, alpha: 1, scale: [1, 1] }
  assert.deepEqual(starts[0], [
    { ...rest, alpha: 0 }, { ...rest, x: -90 }, rest, { ...rest, y: -120 },
  ])
  assert.equal(starts.length, 3)
  assert.deepEqual(cells.map((_, i) => read(400 + i)), Array(4).fill(rest))
  // A metadata refresh, disabled motion or a detached list still publishes once.
  let commits = 0
  const publish = () => { commits++; return 8000 }
  motion.reorder(ui, view, 400, () => assert.fail('superseded projection'))
  motion.reorder(ui, view, 400, publish)
  pending.onFrame()
  motion.reorder(ui, { ...view, motion: 'off' }, 400, publish)
  const measure = scroller.getItemRectInGroup
  scroller.getItemRectInGroup = () => { throw Error('detached') }
  motion.reorder(ui, view, 400, publish)
  pending.onFrame()
  assert.equal(commits, 3)
  assert.equal(starts.length, 3)

  // Crossing works take direct paths. The promoted one remains visible
  // across the intersection, and no special layer survives the animation.
  scroller.getItemRectInGroup = measure
  const scroll = load('state/RootScrollActivity')
  motion.reorder(ui, { ...view, motion: 'synchronized' }, 400, () => {
    cells.splice(0, 2, 'a', 'far')
    // 197 emits onDidScroll during the layout of a shortened history list
    // even at offset zero. That notification cannot cancel this same move.
    scroll.noteRootScroll()
    return 8000
  })
  pending.onFrame()
  assert.deepEqual(inFront.at(-1), ['a'])
  assert.equal(motion.itemZIndex(scroller, 400), 0)
  let whileScrolling = 0
  motion.reorder(ui, view, 400, () => { whileScrolling++; return 8000 })
  assert.equal(whileScrolling, 1, 'scrolling before a new reorder still publishes immediately')
  advance(200)

  // A live spring still paints between slots. The controller can only
  // report the final rectangles. New snapshots must not snap to them.
  let settled
  ui.animateTo = (options, update) => {
    update()
    if (options.onFinish) settled = options.onFinish
  }
  const swap = () => { cells.reverse(); return 8000 }
  motion.reorder(ui, view, 400, swap)
  pending.onFrame()
  pending = undefined
  motion.reorder(ui, view, 400, () => assert.fail('intermediate data'))
  motion.reorder(ui, view, 400, publish)
  assert.equal(pending, undefined)
  settled()
  await Promise.resolve()
  pending.onFrame()
  assert.equal(commits, 4)
})

test('filtering one half of a source pair measures the surviving entry in its new native row', t => {
  const { load } = fixture()
  const { SourceCatalogRows } = load('state/SourceCatalogMotion')
  globalThis.DataOperationType = { ADD: 'add', DELETE: 'delete', RELOAD: 'reload' }
  t.after(() => { delete globalThis.DataOperationType })
  const scroller = { getItemRect: () => ({ x: 0, y: 187, width: 408, height: 258 }) }
  const list = new SourceCatalogRows(() => scroller, row => row.sources)
  const nodes = new Map()
  let warmIcons
  list.data.registerDataChangeListener({ onDatasetChange() {
    // 237 kept the outgoing pair addressable through the layout transaction.
    const row = list.data.getData(0)
    warmIcons = row.item.sources.filter(key => list.motion.transferringCell(key))
    row.item.sources.forEach((key, i) => {
      const id = list.id(row.slot, key)
      if (!nodes.has(id)) nodes.set(id, {
        getPositionToWindow: () => ({ x: 16, y: i ? 313 : 195 }),
        getMeasuredSize: () => ({ width: 1224, height: 352 }),
      })
    })
  } })
  list.replace([{ key: 'a+b', sources: ['a', 'b'] }])
  const read = key => {
    const pose = {}
    list.cell(key).applyNormalAttribute({
      translate: ({ y }) => { pose.y = y }, scale() {}, opacity: alpha => { pose.alpha = alpha },
    })
    return pose
  }
  let frame, start
  const ui = {
    getFrameNodeById: id => nodes.get(id), px2vp: x => x / 3,
    postFrameCallback: callback => { frame = callback },
    animateTo(options, update) {
      if (options.curve && !start && list.data.getData(0).key === 'b+c') start = [read('b'), read('c')]
      update()
      options.onFinish?.()
    },
  }
  list.publish(ui, [{ key: 'b+c', sources: ['b', 'c'] }])
  frame.onFrame()
  assert.deepEqual(start, [{ y: 118, alpha: 1 }, { y: 0, alpha: 0 }])
  assert.deepEqual(read('b'), { y: 0, alpha: 1 })
  assert.deepEqual(warmIcons, ['b'])
  assert.equal(list.motion.transferringCell('b'), false, 'later scrolls load asynchronously')
})

test('restoring all sources exchanges a full screen without waiting on a match below the viewport', t => {
  const { SourceCatalogRows } = fixture().load('state/SourceCatalogMotion')
  globalThis.DataOperationType = { ADD: 'add', DELETE: 'delete', RELOAD: 'reload' }
  t.after(() => { delete globalThis.DataOperationType })
  const scroller = { getItemRect: () => ({ x: 0, y: 0, width: 408, height: 110 }) }
  const list = new SourceCatalogRows(() => scroller, row => row.sources)
  // 237: six native ListItems, but three headings and only four sources.
  // Restoring all puts the first filtered source seventh, below the screen.
  const group = key => ({ key, sources: [] })
  const pair = (...sources) => ({ key: sources.join('+'), sources })
  list.replace([group('all'), pair('g', 'p'), pair('s'), group('ar'), pair('n'), group('bg')])
  let frame, finish
  const ui = {
    getFrameNodeById: () => ({ getPositionToWindow: () => ({ x: 16, y: 195 }),
      getMeasuredSize: () => ({ width: 1224, height: 330 }) }),
    px2vp: value => value / 3,
    postFrameCallback(callback) { frame = callback },
    animateTo(options, update) { update(); if (options.onFinish) finish = options.onFinish },
  }
  list.publish(ui, [group('all'), pair('a', 'b'), pair('c', 'd'), pair('e', 'f'), pair('g', 'h'), pair('i', 'j')])
  frame.onFrame()
  assert.deepEqual(list.data.getData(1).item.sources, ['a', 'b'])
  finish()

  // On 237, typing past the last match used to restart that row's exit
  // on every keystroke and briefly bring it back. No stale row should
  // remain addressable when the next no-match query arrives.
  list.publish(ui, [group('all'), pair('a')])
  frame.onFrame()
  let departing
  list.data.registerDataChangeListener({ onDatasetChange() {
    list.motion.item(scroller, 'b').applyNormalAttribute({ translate() {}, scale() {}, opacity(v) { departing = v } })
  } })
  list.publish(ui, [])
  finish()
  assert.equal(list.empty, true)
  assert.equal(departing, 0, 'an earlier departure must stay invisible when the last match exits')
  list.publish(ui, [])
  assert.equal(list.data.totalCount(), 0)
  const buffer = []
  const sample = () => list.motion.item(scroller, 'b').applyNormalAttribute({
    translate() {}, scale() {}, opacity(value) { buffer.push(value) },
  })
  sample()
  finish()
  sample()
  assert.deepEqual(buffer, [0, 1], 'ArkUI still draws outgoing rows until the transition ends')
})

test('filtered rows fade before reuse and a later choice or privacy change supersedes the pending list', () => {
  const { LibraryGridMotion, removeRetainedKeys } = fixture().load('state/LibraryGridMotion')
  // Three visible slots after a fixed header. Sorting moves one book
  // outside them even though the collection still has the same length.
  const leaving = new Set(['a', 'b', 'c'])
  removeRetainedKeys(['d', 'c', 'b', 'a'], key => key, 2)(leaving, 2, 4)
  assert.deepEqual([...leaving], ['a'])
  const tail = new Set(['a', 'b', 'c'])
  removeRetainedKeys(['b', 'c'], key => key, 2)(tail, 400, 402)
  assert.deepEqual([...tail], ['a'], 'filtering near the end preserves entries at the new tail')
  const motion = new LibraryGridMotion()
  const scroller = { getItemRect: i => ({ x: 0, y: i * 36, width: 240, height: 36 }) }
  let frame, finish
  const ui = {
    postFrameCallback(callback) { frame = callback },
    animateTo(options, update) {
      update()
      if (options.onFinish) finish = options.onFinish
    },
  }
  let rows = ['a', 'b', 'c']
  const show = list => motion.reorder(ui, {
    scroller, itemCount: rows.length, motion: 'staggered', comicIdAt: i => rows[i],
    removeRetained: removeRetainedKeys(list, key => key),
  }, 0, () => { rows = list; return list.length })
  const opacity = () => rows.map((_, i) => {
    let value
    motion.item(scroller, i).applyNormalAttribute({ translate() {}, scale() {}, opacity(v) { value = v } })
    return value
  })
  show(['a', 'c'])
  frame.onFrame()
  assert.deepEqual(opacity(), [1, 0, 1])
  show(['a', 'b', 'c'])
  finish()
  assert.deepEqual(rows, ['a', 'b', 'c'])
  assert.deepEqual(opacity(), [1, 1, 1])
  show([])
  frame.onFrame()
  assert.deepEqual(opacity(), [0, 0, 0])
  motion.reset()
  rows = ['public']
  finish()
  assert.deepEqual(rows, ['public'])
  assert.deepEqual(opacity(), [1])
})

function completeDetailEntry(f, sampler, token, options = {}) {
  const mode = options.mode ?? 'seamless'
  sampler.start(token, mode)
  f.advance(16)
  f.sampleFrame(options.preparationWorkMs ?? 2)
  f.advance(options.extraPrepMs ?? 32)
  sampler.layoutReady(token)
  f.advance(16)
  sampler.animationStarted(token, options.fallback ?? mode)
  for (const workMs of options.animationWorkMs ?? [2]) {
    f.advance(16)
    f.sampleFrame(workMs)
  }
  if (options.beforeFinish) options.beforeFinish()
  sampler.animationFinished(token)
  sampler.finish(token, options.success ?? true)
  assert.equal(f.listening(), false)
}

test('automatic entry weighs frame count and severity at each refresh rate', async () => {
  for (const [refreshRate, tolerated, slow, long, veryLong] of [
    [60, 20, 22, 40, 55], [90, 13.5, 15, 30, 35], [120, 10, 11, 20, 30],
  ]) {
    const scenarios = [
      { times: Array(5).fill(tolerated), switches: false },
      { times: [slow], switches: false },
      { times: [slow, slow], switches: true },
      { times: [long], switches: true },
      { times: [veryLong], switches: true },
    ]
    for (const { times, switches } of scenarios) {
      const f = fixture(), sampler = f.createPerformanceSampler()
      f.display.refreshRate = refreshRate
      await sampler.load(f.context)
      sampler.bindWindow(f.mainWindow)
      for (let token = 1; token <= 2; token++) {
        completeDetailEntry(f, sampler, token, { animationWorkMs: times })
        await new Promise(setImmediate)
        assert.equal(sampler.usesSmooth('seamless'), switches && token === 2,
          `${refreshRate} Hz entry ${token}, frames ${times}`)
      }
    }
  }
})

test('repeated slow automatic entries change only that motion and survive a new app session', async () => {
  const f = fixture(), sampler = f.createPerformanceSampler()
  f.values.set('v1.seamless', true)
  await sampler.load(f.context)
  assert.equal(sampler.usesSmooth('seamless'), false)
  sampler.bindWindow(f.mainWindow)
  // 197 at 120 Hz reported 17.94 and 17.88 ms. The former four-point
  // threshold missed such a frame, and a fast entry used to erase the evidence.
  completeDetailEntry(f, sampler, 1, { preparationWorkMs: 17.94 })
  completeDetailEntry(f, sampler, 2)
  await new Promise(setImmediate)
  assert.equal(sampler.usesSmooth('seamless'), false)
  completeDetailEntry(f, sampler, 3, { preparationWorkMs: 17.88 })
  await new Promise(setImmediate)
  assert.equal(sampler.usesSmooth('seamless'), true)
  assert.equal(sampler.usesSmooth('coverExpand'), false)
  const restarted = f.createPerformanceSampler()
  await restarted.load(f.context)
  assert.equal(restarted.usesSmooth('seamless'), true)
  assert.equal(restarted.usesSmooth('coverExpand'), false)
})

test('two fast entries expire an isolated delay and cancelled or invalid entries do not train Auto', async () => {
  const f = fixture(), sampler = f.createPerformanceSampler()
  await sampler.load(f.context)
  sampler.bindWindow(f.mainWindow)
  const slow = { extraPrepMs: 100 }
  completeDetailEntry(f, sampler, 1, slow)
  completeDetailEntry(f, sampler, 2)
  completeDetailEntry(f, sampler, 3)
  completeDetailEntry(f, sampler, 4, { ...slow, success: false })
  completeDetailEntry(f, sampler, 5, { ...slow, fallback: 'coverExpand' })
  completeDetailEntry(f, sampler, 6, { ...slow, beforeFinish: () => { f.display.rotation = 90 } })
  completeDetailEntry(f, sampler, 7, { ...slow, beforeFinish: () => sampler.cancel() })
  completeDetailEntry(f, sampler, 8, slow)
  await new Promise(setImmediate)
  assert.equal(sampler.usesSmooth('seamless'), false)
  completeDetailEntry(f, sampler, 9, { ...slow, success: false })
  completeDetailEntry(f, sampler, 10, { mode: 'coverExpand', ...slow })
  completeDetailEntry(f, sampler, 11)
  completeDetailEntry(f, sampler, 12, slow)
  await new Promise(setImmediate)
  assert.equal(sampler.usesSmooth('seamless'), true)
  assert.equal(sampler.usesSmooth('coverExpand'), false)
})

test('a failed autosave leaves the initial decision in use and can be retried', async () => {
  const f = fixture(), sampler = f.createPerformanceSampler()
  await sampler.load(f.context)
  sampler.bindWindow(f.mainWindow)
  f.failNextFlush()
  const slow = { animationWorkMs: [11, 11, 11, 11] }
  for (let token = 1; token <= 3; token++) completeDetailEntry(f, sampler, token, slow)
  await new Promise(setImmediate)
  assert.equal(sampler.usesSmooth('seamless'), false)
  assert.equal(f.values.get('v2.seamless'), undefined)
  completeDetailEntry(f, sampler, 4, slow)
  await new Promise(setImmediate)
  assert.equal(sampler.usesSmooth('seamless'), true)
})

test('all three detail modes persist and reload; missing or invalid values use the user-selected cover expansion default', async () => {
  const f = fixture(), store = new f.Store(f.context)
  assert.equal(f.state.detailTransitionMode, 'coverExpand')
  await store.load()
  assert.equal(f.state.detailTransitionMode, 'coverExpand')
  for (const mode of ['system', 'seamless', 'coverExpand']) {
    await store.saveDetailTransitionMode(mode)
    assert.equal(f.values.get('appearance.detailTransitionMode'), mode)
    assert.equal(f.state.detailTransitionMode, mode)
    f.state.detailTransitionMode = 'stale'
    await new f.Store(f.context).load()
    assert.equal(f.state.detailTransitionMode, mode)
  }
  f.values.set('appearance.detailTransitionMode', 'unsupported')
  await store.load()
  assert.equal(f.state.detailTransitionMode, 'coverExpand')
  f.values.delete('appearance.detailTransitionMode')
  await store.load()
  assert.equal(f.state.detailTransitionMode, 'coverExpand')
})

test('a failed detail-mode write restores the saved value and does not publish an uncommitted selection', async () => {
  const f = fixture(), store = new f.Store(f.context)
  await store.saveDetailTransitionMode('system')
  f.failNextFlush()
  await assert.rejects(store.saveDetailTransitionMode('coverExpand'), /disk full/)
  assert.equal(f.values.get('appearance.detailTransitionMode'), 'system')
  assert.equal(f.state.detailTransitionMode, 'system')
  f.values.delete('appearance.detailTransitionMode')
  await store.load()
  f.failNextFlush()
  await assert.rejects(store.saveDetailTransitionMode('coverExpand'), /disk full/)
  assert.equal(f.values.has('appearance.detailTransitionMode'), false)
  assert.equal(f.state.detailTransitionMode, 'coverExpand')
  await store.saveDetailTransitionMode('coverExpand')
  assert.equal(f.state.detailTransitionMode, 'coverExpand')
})

test('automatic detail entry uses the Kirin cutoff and falls back to the OS class for unknown chips', () => {
  const { automaticDetailEntryUsesSkeleton: pick } = fixture()
  assert.equal(pick('Kirin 9000S', false), true)
  assert.equal(pick('Kirin 9020', true), false)
  assert.equal(pick('Kirin 9030', true), false)
  assert.equal(pick('Hi36A0', true), true)
  assert.equal(pick('', false), false)
})

test('read button defaults to tinted and keeps the saved theme after a failed write', async () => {
  const f = fixture(), store = new f.Store(f.context)
  await store.load()
  assert.equal(f.state.detailReadStyle, 'tinted')
  await store.saveDetailReadStyle('themed')
  assert.equal(f.state.detailReadStyle, 'themed')
  f.failNextFlush()
  await assert.rejects(store.saveDetailReadStyle('tinted'), /disk full/)
  assert.equal(f.state.detailReadStyle, 'themed')
  await store.load()
  assert.equal(f.state.detailReadStyle, 'themed')
})

test('themed button opacity survives style changes and rejects off-step values', async () => {
  const f = fixture(), store = new f.Store(f.context)
  await store.load()
  assert.equal(f.state.detailReadOpacity, 60)
  await store.saveDetailReadStyle('themed')
  for (const percent of [30, 100, 70]) {
    await store.saveDetailReadOpacity(percent)
    assert.equal(f.state.detailReadOpacity, percent)
  }
  await store.saveDetailReadStyle('tinted')
  await store.load()
  await store.saveDetailReadStyle('themed')
  for (const percent of [20, 75, 110]) await assert.rejects(store.saveDetailReadOpacity(percent))
  assert.equal(f.state.detailReadOpacity, 70)
  f.failNextFlush()
  await assert.rejects(store.saveDetailReadOpacity(60), /disk full/)
  await store.load()
  assert.equal(f.state.detailReadOpacity, 70)
})

test('detail entry respects the saved override and rolls back a failed write', async () => {
  const f = fixture(), store = new f.Store(f.context)
  await store.load()
  assert.equal(f.state.detailEntryMode, 'auto')
  await store.saveDetailEntryMode('standard')
  f.failNextFlush()
  await assert.rejects(store.saveDetailEntryMode('smooth'), /disk full/)
  assert.equal(f.state.detailEntryMode, 'standard')
  await store.load()
  assert.equal(f.state.detailEntryMode, 'standard')
  await store.saveDetailEntryMode('smooth')
  await store.load()
  assert.equal(f.state.detailEntryMode, 'smooth')
})

test('a device preset remains local and a manual choice wins across reloads, including explicit adaptive', async () => {
  const f = fixture(), store = new f.Store(f.context)
  await store.load()
  f.state.materialLevelPreset = 'off'
  assert.equal(f.state.materialLevel, 'off')
  await store.load()
  assert.equal(f.state.materialLevel, 'off')
  assert.equal(f.values.has('appearance.materialLevel'), false)
  f.failNextFlush()
  await assert.rejects(store.saveMaterialLevel('light'), /disk full/)
  await store.load()
  assert.equal(f.state.materialLevel, 'off')
  for (const level of ['adaptive', 'light', 'off']) {
    await store.saveMaterialLevel(level)
    const restart = fixture()
    restart.values.set('appearance.materialLevel', f.values.get('appearance.materialLevel'))
    await new restart.Store(restart.context).load()
    restart.state.materialLevelPreset = level === 'off' ? 'adaptive' : 'off'
    assert.equal(restart.state.materialLevel, level)
  }
})

test('only a successful local save changes the material level, independently of motion speed', async () => {
  const f = fixture(), store = new f.Store(f.context)
  await store.load()
  assert.equal(f.state.materialLevel, 'adaptive')
  await store.saveAnimationSpeed('fast')
  await store.saveMaterialLevel('light')
  f.failNextFlush()
  await assert.rejects(store.saveMaterialLevel('off'), /disk full/)
  assert.equal(f.state.materialLevel, 'light')
  await store.load()
  assert.equal(f.state.materialLevel, 'light')
  await store.saveMaterialLevel('off')
  await new f.Store(f.context).load()
  assert.equal(f.state.materialLevel, 'off')
  assert.equal(f.state.animationSpeed, 'fast')
  f.values.set('appearance.materialLevel', 'unrecognized')
  await store.load()
  assert.equal(f.state.materialLevel, 'adaptive')
})

test('bottom bar distinguishes an absent legacy setting from either saved switch value', async () => {
  const f = fixture(), store = new f.Store(f.context)
  await store.load()
  assert.equal(f.state.bottomBarDisplayMode, 'adaptive')
  for (const [old, mode] of [[false, 'alwaysShow'], [true, 'hideOnScroll']]) {
    f.values.set('appearance.autoHideBottomBar', old)
    await store.load()
    assert.equal(f.state.bottomBarDisplayMode, mode)
  }
  await store.saveBottomBarDisplayMode('adaptive')
  await new f.Store(f.context).load()
  assert.equal(f.state.bottomBarDisplayMode, 'adaptive', 'an explicit new choice wins on restart')
})

test('adaptive bottom bar and independent top chrome share one window matrix including phone landscape', () => {
  const { shouldHideBottomBarOnScroll: hides } = fixture().load('model/BottomBarDisplayMode')
  const { isCompactChromeWindow: compact, resolveDynamicHideTitleBarFlags: flags } = fixture().load('model/WindowChromePolicy')
  const matrix = [
    // [name, widthVp, heightVp, expectedCompact]
    ['Pura X outer', 326, 326, true],
    ['Pura X Max outer portrait', 459, 672, true],
    ['Pura X Max outer landscape', 672, 459, true],
    ['Pura X inner portrait', 440, 707, false],
    ['Pura X inner landscape', 707, 440, true],
    ['Pura X View portrait', 440, 744, false],
    ['Pura X View landscape', 744, 440, true],
    ['Pura X Max inner portrait', 664, 939, false],
    ['Pura X Max inner landscape', 939, 664, false],
    ['Mate 60 portrait', 374, 827, false],
    ['Mate 60 landscape', 827, 374, true],
    ['MatePad portrait', 711, 1137, false],
    ['MatePad landscape', 1137, 711, false],
    ['Short floating window', 459, 258, true],
    ['Threshold 499 height', 900, 499, true],
    ['Threshold 500 height', 900, 500, false],
  ]
  for (const [label, width, height, expected] of matrix) {
    assert.equal(compact(width, height), expected, label)
    assert.equal(hides('adaptive', width, height), expected, `${label} adaptive`)
    assert.equal(hides('alwaysShow', width, height), false, `${label} alwaysShow`)
    assert.equal(hides('hideOnScroll', width, height), true, `${label} hideOnScroll`)
    assert.deepEqual(flags(width, height, false, false, false), {
      hideTitleArea: expected,
      hideBottomBuilder: expected,
      hideStatusBar: false,
    }, `${label} flags`)
    assert.deepEqual(flags(width, height, true, false, true), {
      hideTitleArea: true,
      hideBottomBuilder: false,
      hideStatusBar: false,
    }, `${label} blocked keeps caller base flags`)
  }
  assert.equal(compact(0, 0), false)
  assert.equal(compact(NaN, 300), false)
})

test('resume actions preserve the old switch and publish a new mode only after it is saved', async () => {
  const f = fixture(), store = new f.Store(f.context)
  await store.load()
  assert.equal(f.state.resumeMiniBarMode, 'expand')
  f.values.set('appearance.showResumeMiniBar', false)
  await store.load()
  assert.equal(f.state.resumeMiniBarMode, 'off')
  f.values.set('appearance.showResumeMiniBar', true)
  await store.load()
  assert.equal(f.state.resumeMiniBarMode, 'expand')
  await store.saveResumeMiniBarMode('read')
  f.failNextFlush()
  await assert.rejects(store.saveResumeMiniBarMode('off'), /disk full/)
  assert.equal(f.state.resumeMiniBarMode, 'read')
  await new f.Store(f.context).load()
  assert.equal(f.state.resumeMiniBarMode, 'read')
  for (const mode of ['off', 'expand']) {
    await store.saveResumeMiniBarMode(mode)
    await new f.Store(f.context).load()
    assert.equal(f.state.resumeMiniBarMode, mode)
  }
})

test('one saved speed controls duration and stagger without changing an active transition', async () => {
  const f = fixture(), store = new f.Store(f.context)
  await store.load()
  const balanced = f.motion()
  assert.equal(balanced.duration(420), 420)
  assert.equal(balanced.delay(220), 220)
  await store.saveAnimationSpeed('elegant')
  const opening = f.motion()
  assert.ok(opening.duration(420) > balanced.duration(420))
  assert.ok(opening.delay(220) > balanced.delay(220))
  await store.saveAnimationSpeed('fast')
  await store.load()
  assert.ok(f.motion().duration(420) < balanced.duration(420))
  assert.ok(f.motion().response < balanced.response)
  assert.ok(opening.response > balanced.response)
  f.failNextFlush()
  await assert.rejects(store.saveAnimationSpeed('balanced'), /disk full/)
  await store.load()
  assert.equal(f.state.animationSpeed, 'fast')
  f.values.set('appearance.animationSpeed', 'unrecognized')
  await store.load()
  assert.equal(f.state.animationSpeed, 'balanced')
})
