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
