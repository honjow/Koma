const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs'), path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

function fixture(applySync = action => action()) {
  const modules = new Map(), states = new Map(), timers = new Map()
  const operations = { PUSH: 1, POP: 2 }
  let timerId = 0, sourceCurrent = true, navigations = 0, resolveCapture
  const capture = new Promise(resolve => { resolveCapture = resolve })
  const stack = { size: () => 0, getAllPathName: () => [] }
  function load(file) {
    if (modules.has(file)) return modules.get(file)
    const exports = {}; modules.set(file, exports)
    const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets', file + '.ets'), 'utf8')
    const js = ts.transpileModule(source, { compilerOptions: {
      target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS, experimentalDecorators: true,
    } }).outputText
    new Function('require', 'exports', 'ObservedV2', 'Trace', 'Curve', 'NavigationOperation', 'Color',
      'setTimeout', 'clearTimeout', js)(name => {
      if (name === '@kit.ArkUI') return {
        FrameCallback: class {}, UIUtils: { applySync }, KeyboardAvoidMode: { NONE: 0 },
        // Capture recovery does not run native animation; provide the SDK's
        // curve factory without changing this fixture's linear timing model.
        curves: { cubicBezierCurve: () => ({ interpolate: x => x }) },
        AppStorageV2: { connect(_type, key, factory) {
          if (!states.has(key)) states.set(key, factory())
          return states.get(key)
        } },
      }
      if (name === '@kit.BasicServicesKit') return { systemDateTime: { getUptime: Date.now, TimeType: { STARTUP: 1 } } }
      if (name === '@kit.PerformanceAnalysisKit') return { hiTraceMeter: { startTrace() {}, finishTrace() {} } }
      if (name === '../common/RouterHelper') return { RouterHelper: { getAppPathStack: () => stack } }
      if (name === '../common/Constants') return { RouteName: { MANGA_DETAIL: 'MangaDetailPage' } }
      if (name === '../theme/ThemeConstants') return { ThemeConstants: { RADIUS_COVER: 12, RADIUS_CARD: 16,
        TITLE_BAR_HEIGHT: 56, FLOATING_TAB_BAR_CLEARANCE: 104 } }
      if (name === '../diagnostics/DiagnosticLogger') return { DiagnosticLogger: { info() {}, exception() {} } }
      if (name === '../i18n/AppStrings') return { AppStrings: { get: key => key } }
      if (name === './MangaDetailEntryPerformance') return { mangaDetailEntryPerformance: {} }
      if (name.startsWith('.')) return load(path.posix.normalize(path.posix.join(path.posix.dirname(file), name)))
      throw Error('Unexpected import ' + name)
    }, exports, () => {}, () => {}, { Linear: 0 }, operations, { Transparent: 0 }, (action, delay) => {
      const id = ++timerId; timers.set(id, { action, delay }); return id
    }, id => timers.delete(id))
    return exports
  }
  const Coordinator = load('navigation/MangaDetailTransitionCoordinator').MangaDetailTransitionCoordinator
  const { connectMangaDetailTransition, MangaDetailTransitionPhase: Phase, MangaDetailReturnLayout } =
    load('state/MangaDetailTransitionState')
  const state = connectMangaDetailTransition()
  const root = { width: 400, height: 800 }
  const ui = {
    px2vp: value => value,
    getComponentUtils: () => ({ getRectangleById: id => ({
      size: id === 'source-card' ? { width: 120, height: 240 } : root,
      windowOffset: { x: 0, y: 0 },
    }) }),
    getComponentSnapshot: () => ({ get: () => capture }),
  }
  return {
    load, Coordinator, Phase, MangaDetailReturnLayout, state, ui, root, get navigations() { return navigations },
    stageReplacement: () => {
      state.eligible = true
      state.phase = Phase.OPEN
      state.galleryId = '9'
      state.refreshSourceLayout = () => MangaDetailReturnLayout.CHANGED
      return Coordinator.prepareShelfReplacementReturn(9, 'work-B')
    },
    transition: (from, to, op) => Coordinator.transition(ui, from, to, operations[op]),
    start: () => Coordinator.open(ui, 'source-card', () => { navigations++ }, '', '', undefined,
      () => sourceCurrent),
    leaveSource: () => { sourceCurrent = false },
    fireDeadline: () => {
      const timer = [...timers.values()].find(item => item.delay === 4500)
      assert.ok(timer, 'capture owns a bounded deadline')
      timer.action()
    },
    completeCapture: resolveCapture,
  }
}

test('keyboard handoff accepts a one-pixel layout remainder at low density, while a clipped root still waits', async () => {
  const f = fixture(), frames = []
  const area = f.load('state/LayoutSafeAreaState').connectLayoutSafeArea()
  const ui = f.ui
  ui.px2vp = px => px / 1.5
  ui.vp2px = vp => vp * 1.5
  area.keyboardHeight = 220
  area.cutoutLayout = { window: { height: ui.px2vp(802) } }
  let avoid = 1, snapshots = 0
  ui.getKeyboardAvoidMode = () => avoid
  ui.setKeyboardAvoidMode = mode => { avoid = mode }
  ui.postFrameCallback = cb => frames.push(cb)
  const capture = ui.getComponentSnapshot()
  ui.getComponentSnapshot = () => { snapshots++; return capture }
  const pending = f.start()
  frames.shift().onIdle(); await Promise.resolve()
  assert.equal(snapshots, 0, 'the root is still two physical pixels too short')
  f.root.height = 801
  frames.shift().onIdle(); await Promise.resolve()
  assert.equal(snapshots, 1, 'take the card snapshot without waiting for the 4500 ms fallback')
  f.leaveSource()
  f.completeCapture({ release: async () => {} })
  await pending
  assert.equal(avoid, 1, 'retiring the source restores its keyboard policy')
  assert.equal(f.navigations, 0)
})

test('capture deadline falls back once to ordinary details and releases the late snapshot', async () => {
  const f = fixture(), pending = f.start()
  f.fireDeadline()
  assert.equal(f.navigations, 1)
  assert.equal(f.state.eligible, false)
  let releases = 0
  f.completeCapture({ release: async () => { releases++ } })
  await pending
  assert.equal(f.navigations, 1)
  assert.equal(releases, 1)
})

test('leaving the source before the capture deadline cancels navigation and releases late pixels', async () => {
  const f = fixture(), pending = f.start()
  f.leaveSource()
  f.fireDeadline()
  let releases = 0
  f.completeCapture({ release: async () => { releases++ } })
  await pending
  assert.equal(f.navigations, 0)
  assert.equal(f.state.eligible, false)
  assert.equal(releases, 1)
})

test('a replacement detail uses ordinary push and owns only its own custom return', () => {
  const f = fixture()
  const shelf = { name: '' }
  const original = { name: 'MangaDetailPage', param: { transitionToken: 9 } }
  const token = f.stageReplacement()
  assert.ok(token)
  const replacement = { name: 'MangaDetailPage', param: { transitionToken: token } }

  assert.equal(f.transition(shelf, replacement, 'PUSH'), undefined)
  assert.equal(f.transition(original, shelf, 'POP'), undefined)
  assert.equal(typeof f.transition(replacement, shelf, 'POP')?.transition, 'function')
})

test('route ownership is released once even when synchronous refresh fails before or after the mutation', () => {
  for (const before of [true, false]) {
    const { Coordinator, Phase, MangaDetailReturnLayout, state } = fixture(action => {
      if (!before) action()
      throw Error('refresh failed')
    })
    const events = []
    state.owns = () => true
    state.phase = Phase.OPEN
    state.refreshSourceLayout = () => MangaDetailReturnLayout.SOURCE_NOT_VISIBLE
    state.finishRouteContext = () => events.push('release')
    Coordinator.preparePop({}, 123, system => events.push(system ? 'system' : 'custom'))
    assert.deepEqual(events, ['release', 'system'])

    const frames = []
    state.beginPostPopHandoff = () => { events.push('begin'); return true }
    state.postPopHandoffActive = () => true
    Coordinator.finishPostPopHandoff({ postFrameCallback: f => frames.push(f) }, () => events.push('done'))
    frames.shift().onIdle()
    assert.deepEqual(events, ['release', 'system', 'begin'])
    frames.shift().onIdle()
    assert.deepEqual(events, ['release', 'system', 'begin', 'done'])
  }
})

test('reader return uses the current MiniBar surface, not the entry size or artwork', () => {
  const { load } = fixture()
  const { ReadButtonTransition } = load('navigation/ReadButtonTransition')
  const { ReaderEntrySurface } = load('state/ReaderEntrySurface')
  load('state/LayoutSafeAreaState').connectLayoutSafeArea().windowSizeVp = { width: 440, height: 720 }
  const surface = new ReaderEntrySurface()
  let target = { artworkId: 'expanded', left: 80, bottom: 24, width: 280, height: 56 }
  surface.readButtonBounds = () => target
  const captured = [], released = []
  const ui = {
    getComponentSnapshot: () => ({ getSync(id) {
      captured.push(id)
      return { release: async () => { released.push(id) } }
    } }),
    animateTo: (_, apply) => apply(),
    createAnimator: () => ({ play() { this.onFrame(1); this.onFinish() } }),
    keyframeAnimateTo: (opts, frames) => { frames.forEach(frame => frame.event()); opts.onFinish() },
  }
  const flight = ReadButtonTransition.capture(ui, surface)
  assert.equal(flight.width, 280)
  assert.equal(flight.fillsFrame, false)
  const open = flight.transition(ui, true)
  open.transition({ finishTransition: () => open.onTransitionEnd(true) })
  assert.equal(flight.active, false)
  const close = flight.transition(ui, false, run => {
    target = { artworkId: 'collapsed', left: 374, bottom: 30, width: 44, height: 44, fillsFrame: true }
    run()
  })
  close.transition({ finishTransition: () => close.onTransitionEnd(true) })
  assert.deepEqual(captured, ['expanded', 'collapsed'])
  assert.deepEqual(released, captured)
  assert.equal(flight.width, 44)
  assert.equal(flight.height, 44)
  assert.equal(flight.radius, 22)
  assert.equal(flight.fillsFrame, true)
  assert.equal(flight.offsetX + (440 - flight.width) / 2, 374)
  assert.equal(flight.offsetY + (720 - flight.height) / 2, 646)
  assert.equal(surface.readButtonInTransition, false)
  // The slot still has a position and a contour when snapshotting fails.
  const roundTrip = () => {
    const circle = ReadButtonTransition.capture(ui, surface)
    assert.ok(circle)
    const bounds = () => ({ width: circle.width, height: circle.height, radius: circle.radius,
      x: circle.offsetX, y: circle.offsetY })
    const origin = bounds()
    let pose
    ui.createAnimator = () => ({ play() {
      this.onFrame(0.25)
      pose = bounds()
      this.onFrame(1)
      this.onFinish()
    } })
    const enter = circle.transition(ui, true)
    enter.transition({ finishTransition: () => enter.onTransitionEnd(true) })
    const exit = circle.transition(ui, false, run => run())
    exit.transition({ finishTransition: () => exit.onTransitionEnd(true) })
    assert.deepEqual(bounds(), origin)
    return pose
  }
  const pose = roundTrip()
  // The diameter has nearly doubled, but the corners are still nearly round.
  assert.ok(pose.width > 80 && pose.radius / pose.width > 0.4 && pose.radius / pose.width < 0.5)
  ui.getComponentSnapshot = () => ({ getSync() { throw new Error('cover detached') } })
  assert.deepEqual(roundTrip(), pose)
  target = undefined
  assert.equal(ReadButtonTransition.capture(ui, surface), undefined)
})

test('a reader card returns to the same visible work after relayout and never targets a clipped neighbour', () => {
  const { load } = fixture()
  const { ReadButtonTransition } = load('navigation/ReadButtonTransition')
  const { ReaderCardEntry, readerCardBounds } = load('state/ReaderEntrySurface')
  load('state/LayoutSafeAreaState').connectLayoutSafeArea().windowSizeVp = { width: 440, height: 720 }
  let position = { x: 12, y: 107 }
  const captured = [], released = []
  const ui = {
    px2vp: px => px / 3,
    getComponentSnapshot: () => ({ getSync(id) {
      captured.push([id, position.x])
      return { release: async () => { released.push(id) } }
    } }),
    getFrameNodeById: id => id === 'work-a' && position && {
      getPositionToWindowWithTransform: () => position,
      getMeasuredSize: () => ({ width: 600, height: 528 }),
    },
    createAnimator: () => ({ play() { this.onFrame(1); this.onFinish() } }),
    keyframeAnimateTo(options, frames) { frames.forEach(frame => frame.event()); options.onFinish() },
    animateTo(options, apply) { apply(); options.onFinish?.() },
  }
  const source = new ReaderCardEntry(() => readerCardBounds(ui, 'work-a', 24, 95, 72))
  const flight = ReadButtonTransition.capture(ui, source)
  assert.equal(flight.radius, 24)
  assert.equal(flight.width, 200)
  const open = flight.transition(ui, true)
  open.transition({ finishTransition: () => open.onTransitionEnd(true) })
  const close = flight.transition(ui, false, run => {
    position = { x: 228, y: 147 }
    run()
  })
  close.transition({ finishTransition: () => close.onTransitionEnd(true) })
  assert.equal(flight.offsetX + (440 - flight.width) / 2, 228)
  assert.equal(flight.offsetY + (720 - flight.height) / 2, 147)
  assert.equal(flight.radius, 24)
  assert.deepEqual(captured, [['work-a', 12], ['work-a', 228]])
  assert.deepEqual(released, ['work-a', 'work-a'])
  for (position of [{ x: 436, y: 110 }, { x: 0, y: 45 }, { x: 12, y: 512 }, undefined]) {
    assert.equal(ReadButtonTransition.capture(ui, source), undefined)
  }
  position = { x: 12, y: 107 }
  ui.getComponentSnapshot = () => ({ getSync() { throw new Error('node recycled') } })
  assert.equal(ReadButtonTransition.capture(ui, source), undefined)
})

test('a record moving under detail invalidates its snapshot and a recycled slot cannot receive either return', () => {
  const { load, Coordinator, state, MangaDetailReturnLayout: Layout } = fixture()
  const { ReadingRecordTransition } = load('navigation/ReadingRecordTransition')
  load('state/LayoutSafeAreaState').connectLayoutSafeArea().windowSizeVp = { width: 440, height: 720 }
  let record = { chapter: '4.1' }, y = 128, refresh
  const ui = {
    px2vp: px => px / 3,
    getFrameNodeById: () => ({
      getPositionToWindowWithTransform: () => ({ x: 12, y }),
      getMeasuredSize: () => ({ width: 1248, height: 240 }),
    }),
  }
  Coordinator.open = (_ui, id, _navigate, _surface, _coverId, _source, _active, measure) => {
    state.sourceComponentId = id
    refresh = measure
  }
  const route = new ReadingRecordTransition(ui, 'updates', '4.1:0', () =>
    record && { record, radius: { topLeft: y === 128 ? 24 : 0, bottomLeft: 0 } })
  route.detail({}, () => {})
  const reader = route.reader()
  assert.equal(refresh(), Layout.UNCHANGED)
  assert.equal(reader.readButtonBounds().radius.topLeft, 24)
  y = 285
  assert.equal(refresh(), Layout.CHANGED)
  assert.equal(state.sourceSurfaceRadius.topLeft, 0)
  assert.equal(reader.readButtonBounds().radius.topLeft, 0)
  assert.equal(reader.readButtonBounds().bottom, 355)
  y = 128
  record = { chapter: '4.1', read: true }
  assert.equal(refresh(), Layout.CHANGED)
  record = undefined
  assert.equal(refresh(), Layout.SOURCE_NOT_VISIBLE)
  assert.equal(reader.readButtonBounds(), undefined)
})

test('interrupting a card expansion completes both navigation proxies without ending the return early', () => {
  const { load } = fixture()
  const { ReadButtonTransition } = load('navigation/ReadButtonTransition')
  const { ReaderCardEntry } = load('state/ReaderEntrySurface')
  load('state/LayoutSafeAreaState').connectLayoutSafeArea().windowSizeVp = { width: 440, height: 720 }
  const finished = [], callbacks = []
  const ui = {
    getComponentSnapshot: () => ({ getSync: () => ({ release: async () => {} }) }),
    animateTo(_options, apply) { apply() },
    createAnimator: () => ({ play() { this.onFrame(0.4) }, cancel() { callbacks.push(this.onCancel) } }),
    keyframeAnimateTo(options, frames) { frames.forEach(frame => frame.event()); callbacks.push(options.onFinish) },
  }
  const source = new ReaderCardEntry(() => ({ artworkId: 'one', left: 12, bottom: 300,
    width: 200, height: 176, radius: 24 }))
  const flight = ReadButtonTransition.capture(ui, source)
  for (const opening of [true, false]) {
    const nav = flight.transition(ui, opening)
    nav.transition({ finishTransition() { finished.push(opening); nav.onTransitionEnd(true) } })
    if (opening) {
      assert.ok(flight.width > 200 && flight.height > 176)
      assert.ok(flight.label && flight.opacity > 0 && flight.opacity < 1)
      // The native curve is linear in this fixture. Sample the first
      // half of the real window travel, where #359 reaches 80% brightness.
      const progress = (flight.width - 200) / (440 - 200)
      assert.ok(progress < 0.5)
      assert.ok(Math.abs(source.readerBackdropScale - (1 - 0.06 * progress)) < 0.001)
      assert.ok(Math.abs(source.readerBackdropBrightness - (1 - 0.2 * progress / 0.5)) < 0.001)
    }
  }
  callbacks.shift()()
  assert.deepEqual(finished, [true])
  assert.equal(source.readButtonInTransition, true)
  assert.equal(flight.width, 200)
  callbacks.shift()()
  assert.deepEqual(finished, [true, false])
  assert.equal(source.readButtonInTransition, false)
  assert.equal(source.readerBackdropScale, 1)
  assert.equal(source.readerBackdropBrightness, 1)
})
