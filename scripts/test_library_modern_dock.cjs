const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { resolve } = require('node:path')
const { test } = require('node:test')
const { runInNewContext } = require('node:vm')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const read = file => readFileSync(resolve(__dirname, '../entry/src/main/ets', file), 'utf8')

const ScrollState = { Idle: 0, Scroll: 1, Fling: 2 }

// Execute the production Scroll callback, pane handler and header state without rendering ArkUI.
function shelfLogic() {
  const parse = source => ts.createSourceFile('shelf.ts', source, ts.ScriptTarget.Latest, true)
  const findClass = (tree, name) => tree.statements.find(n => ts.isClassDeclaration(n) && n.name?.text === name)
  const page = parse(read('pages/LibraryPage.ets').replace('struct LibraryPage', 'class LibraryPage'))
  const owner = findClass(page, 'LibraryPage')
  const method = name => owner.members.find(m => m.name?.text === name)
  function scrollCallback(node) {
    if (ts.isCallExpression(node) && node.expression.name?.text === 'onDidScroll') return node.arguments[0]
    return ts.forEachChild(node, scrollCallback)
  }
  const outer = scrollCallback(method('ModernSharedFeed'))
  const header = parse(read('components/LibraryModernHeader.ets'))
  const state = findClass(header, 'LibraryModernHeaderState')
  const source = [
    findClass(parse(read('theme/ThemeConstants.ets')), 'ThemeConstants').getText(),
    header.text.slice(header.statements.find(ts.isVariableStatement).getStart(), state.end),
    'export class Shelf {',
    'outerScrolled = ' + outer.getText() + ';',
    ...['onModernScroll', 'paneScrolled', 'updateModernPaneSeparation', 'dockModernCategory', 'onModernOuterScrollStop']
      .map(name => method(name).getText()),
    '}',
  ].join('\n')
  const code = ts.transpileModule(source, { compilerOptions: {
    target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS, experimentalDecorators: true,
  } }).outputText
  const ports = { exports: {}, $r: key => key, Trace() {}, ObservedV2() {}, ScrollState, Curve: { EaseOut: 'easeOut' } }
  runInNewContext(code, ports)
  return ports.exports
}

const { Shelf, LibraryModernHeaderState, LIBRARY_CHIP_ROW_HEIGHT } = shelfLogic()

test('releasing the server shelf between header positions leaves an actionable title', () => {
  // 237 stopped at 29 and 32 vp with neither full actions nor docked search tappable.
  for (const drop of [29, 32]) {
    const header = new LibraryModernHeaderState()
    const dock = LIBRARY_CHIP_ROW_HEIGHT
    let y = dock - drop
    header.setHeader(false, y, 39)
    const shelf = Object.assign(new Shelf(), {
      host: {}, modernHeader: header, modernOuterOffset: y, modernOuterMounted: true,
      shelfStatusInset: () => 39, onRootScroll() {},
      getUIContext: () => ({ animateTo: (_, fn) => fn() }),
      modernOuterScroller: {
        currentOffset: () => ({ yOffset: y }), isAtEnd: () => y === dock,
        scrollTo: options => { y = options.yOffset },
      },
    })
    shelf.onModernOuterScrollStop()
    shelf.outerScrolled(0, ScrollState.Idle)
    assert.equal(header.expandedActions, 1)
    assert.equal(header.railDrop, dock)
  }
})

test('tapping a category still completes the last physical pixel of docking', () => {
  const header = new LibraryModernHeaderState()
  header.setHeader(true, 0, 40)
  const target = header.dockTarget()
  let yOffset = target - 1 / 3
  let requests = 0
  const shelf = Object.assign(new Shelf(), {
    modernHeader: header, shelfStatusInset: () => 40, onRootScroll() {}, warmModernNeighbors() {},
    modernOuterScroller: {
      currentOffset: () => ({ yOffset }), isAtEnd: () => yOffset === target,
      scrollTo(options) { requests++; yOffset = options.yOffset },
    },
  })
  shelf.outerScrolled(0, ScrollState.Scroll)
  assert.equal(header.docked, false)
  shelf.dockModernCategory()
  assert.equal(yOffset, target)
  shelf.outerScrolled(0, ScrollState.Scroll)
  assert.equal(header.docked, true)
  assert.ok(!shelf.modernDocking, 'a tiny move must not depend on an animation stop callback')
  shelf.dockModernCategory()
  assert.equal(requests, 1, 'an already docked header stays put')
})

// A 256 vp header stopped at 831/832 px on 197 and 607/608 px on 103.
// The same offset just before the end must not turn on the docked materials.
for (const [density, missingPx] of [[3.25, 1], [2.375, 1], [3, 0]]) {
  test(`modern shelf docks and reveals only the title at density ${density}`, () => {
    const header = new LibraryModernHeaderState()
    const pane = { attached: true, offset: 0 }
    header.setHeader(true, 0, 40)
    const shelf = Object.assign(new Shelf(), {
      modernHeader: header, activeModernPane: pane, gridMotion: { leading: () => 0 },
      shelfStatusInset: () => 40, onRootScroll() {},
    })
    function outer(yOffset, atEnd) {
      shelf.modernOuterScroller = { currentOffset: () => ({ yOffset }), isAtEnd: () => atEnd }
      shelf.outerScrolled(0, ScrollState.Scroll)
    }

    const target = header.dockTarget()
    outer(0, true)
    assert.equal(header.docked, false, 'an unmeasured scroll must stay expanded')
    outer(target - 1 / density, false)
    assert.equal(header.docked, false, 'one pixel early is still scrolling')
    outer(target - missingPx / density, true)
    assert.equal(header.docked, true, 'the outer scroll reached its actual end')
    assert.equal(header.expandedActions, 0)
    shelf.paneScrolled(pane, 360, ScrollState.Fling)
    shelf.paneScrolled(pane, 260, ScrollState.Scroll)
    assert.equal(header.docked, true)
    assert.equal(header.railDrop, LIBRARY_CHIP_ROW_HEIGHT)
    assert.equal(header.expandedActions, 1)
    // On 197 pinch and card switches recenter and correct the list while
    // idle. Neither offset is a drag, even when it spans several screens.
    shelf.paneScrolled(pane, 888.898137, ScrollState.Idle)
    shelf.paneScrolled(pane, 437.412, ScrollState.Idle)
    assert.equal(header.railDrop, LIBRARY_CHIP_ROW_HEIGHT)
    assert.equal(header.expandedActions, 1, 'the revealed buttons must still accept a tap')
    shelf.paneScrolled(pane, 442.412, ScrollState.Scroll)
    assert.equal(header.railDrop, LIBRARY_CHIP_ROW_HEIGHT - 5)
    shelf.paneScrolled(pane, 826, ScrollState.Scroll)
    assert.equal(header.expandedActions, 0)
    shelf.paneScrolled(pane, 0, ScrollState.Fling)
    outer(target - 1 / density, false)
    assert.equal(header.docked, false)
  })
}

for (const compact of [true, false]) {
  test(`reverse fling follows the actual list offset with compact chrome ${compact}`, () => {
    const inset = 40
    const header = new LibraryModernHeaderState()
    header.setHeader(true, 0, inset)
    header.setCollapseAllChrome(compact)
    const pane = { attached: true, offset: 0 }
    const shelf = Object.assign(new Shelf(), {
      modernHeader: header, activeModernPane: pane, gridMotion: { leading: () => 0 },
      modernOuterScroller: { currentOffset: () => ({ yOffset: header.dockTarget() }), isAtEnd: () => true },
      shelfStatusInset: () => inset, onRootScroll() {},
    })
    const scroll = (position, state) => shelf.paneScrolled(pane, position, state)
    let finishSettle
    const settle = () => header.settle({ animateTo: (options, apply) => {
      apply()
      finishSettle = options.onFinish
    } }, inset)
    shelf.outerScrolled(0, ScrollState.Scroll)
    scroll(500, ScrollState.Scroll)
    const hide = compact ? header.maxChromeHide() : 0
    if (compact) assert.equal(hide, 36)
    assert.equal(header.hideProgress(), compact ? 1 : 0)
    assert.equal(header.chromeHideOffset, hide)
    assert.equal(header.railDrop, 0)
    scroll(400, ScrollState.Idle)
    pane.restoring = true
    scroll(100, ScrollState.Fling)
    pane.restoring = false
    assert.equal(header.chromeHideOffset, hide)
    assert.equal(header.railDrop, 0)

    if (compact) {
      scroll(384, ScrollState.Fling)
      assert.equal(header.chromeHideOffset, hide - 16)
      assert.equal(header.hideProgress(), (hide - 16) / hide)
      // A short fling can stop before the original halfway snap point.
      settle()
      assert.equal(header.hideProgress(), 0)
      assert.equal(header.chromeSettling, true, 'input stays disabled during the final fade-in')
      finishSettle()
      assert.equal(header.chromeSettling, false)
      scroll(470, ScrollState.Scroll)
      scroll(460, ScrollState.Fling)
      settle()
      assert.equal(header.chromeSettling, true)
      const interruptedFinish = finishSettle
      header.setCollapseAllChrome(false)
      assert.equal(header.chromeSettling, false)
      assert.equal(header.hideProgress(), 0)
      header.setCollapseAllChrome(true)
      scroll(470, ScrollState.Scroll)
      settle()
      interruptedFinish()
      assert.equal(header.chromeSettling, true, 'a discarded transition cannot unlock a later one')
      finishSettle()
      scroll(600, ScrollState.Scroll)
      scroll(600 - hide, ScrollState.Fling)
      assert.equal(header.chromeHideOffset, 0)
      assert.equal(header.railDrop, 0)
    }
    const start = compact ? 600 - hide : 400
    scroll(start - 8, ScrollState.Fling)
    assert.equal(header.railDrop, 8)
    scroll(start - 26, ScrollState.Fling)
    assert.equal(header.railDrop, 26)
    scroll(start - LIBRARY_CHIP_ROW_HEIGHT - 1, ScrollState.Fling)
    assert.equal(header.railDrop, LIBRARY_CHIP_ROW_HEIGHT)
    assert.equal(header.expandedActions, 1)
    settle()
    scroll(700, ScrollState.Idle)
    scroll(0, ScrollState.Idle)
    assert.equal(header.railDrop, LIBRARY_CHIP_ROW_HEIGHT)
    assert.equal(header.chromeHideOffset, 0)
    scroll(16, ScrollState.Scroll)
    assert.equal(header.railDrop, LIBRARY_CHIP_ROW_HEIGHT - 16)
  })
}

test('compact chrome follows drag and reverse drag over the same distance with or without a status bar', () => {
  for (const inset of [0, 39]) {
    const header = new LibraryModernHeaderState()
    header.setHeader(false, LIBRARY_CHIP_ROW_HEIGHT, inset)
    header.setCollapseAllChrome(true)
    const scroll = (body, state = ScrollState.Scroll) => header.scroll(header.dockTarget(), body, state, inset)
    const travel = header.maxChromeHide()
    scroll(100, ScrollState.Idle)
    for (const fraction of [0, 0.25, 0.5, 0.75, 1, 0.75, 0.5, 0.25, 0]) {
      scroll(100 + fraction * travel)
      assert.equal(header.hideProgress(), fraction)
    }
  }
})

test('leaving the compact dock cancels an in-flight hide even if nested offsets cancel out', () => {
  const header = new LibraryModernHeaderState()
  const inset = 39
  header.setHeader(false, LIBRARY_CHIP_ROW_HEIGHT, inset)
  header.setCollapseAllChrome(true)
  const dock = header.dockTarget()
  header.scroll(dock, 100, ScrollState.Idle, inset)
  header.scroll(dock, 120, ScrollState.Scroll, inset)
  header.settle({ animateTo: (_, apply) => apply() }, inset)
  assert.equal(header.hideProgress(), 1)
  assert.equal(header.chromeSettling, true)

  header.scroll(dock - 1, 121, ScrollState.Scroll, inset)
  assert.equal(header.hideProgress(), 0)
  assert.equal(header.chromeSettling, false)
})
