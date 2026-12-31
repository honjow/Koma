const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

// Exercise the real component lifecycle without ArkUI rendering or a wall clock.
const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/MangaDetailPage.ets'), 'utf8')
const start = source.indexOf('struct DetailSecondaryActions')
const body = source.slice(start, source.indexOf('  build()', start))
  .replace('struct ', 'class ').replace(/@Monitor\(.*\)|@(Local|Require|Param|BuilderParam)\s*/g, '')
const js = ts.transpileModule(body + '}', { compilerOptions: { target: ts.ScriptTarget.ES2020 } }).outputText
const identity = {}
const Actions = new Function('controlFeedback', 'TransitionEffect', 'ThemeConstants', 'appMotion',
  'CONTROL_CHANGE_MS', js + '; return DetailSecondaryActions')(
  () => ({ duration: 256 }), { IDENTITY: identity }, { ACTION_CHIP_HEIGHT: 32 },
  () => ({ duration: ms => ms * 1.28 }), 200)
function mount(ready, motionOff = false) {
  const durations = []
  const row = Object.assign(new Actions(), {
    sourceId: 'source', workId: 'a', foreground: true, ready, motionOff, durations, gap: 12, server: false,
    getUIContext: () => ({
      createAnimator: options => ({
        play() { durations.push(options.duration) },
        cancel() { this.onFinish() }
      }),
      animateTo: (options, change) => { assert.equal(options.duration, 256); change() }
    })
  })
  row.aboutToAppear()
  return row
}

test('the wide row gives up space progressively for two or three icons on the same work', () => {
  for (const server of [false, true]) {
    const row = mount(false)
    row.server = server
    row.gap = server ? 8 : 12
    const width = server ? 120 : 88
    assert.equal(row.showLibrary, false)
    row.ready = true
    row.updateActions()
    assert.equal(row.actionInset(), 0)
    const animator = row.animator
    for (const value of [0, 0.25, 0.5, 0.75, 1]) {
      animator.onFrame(value)
      assert.equal(row.actionInset(), width * value)
      assert.equal(row.showLibrary, true)
      row.updateActions()
    }
    animator.onFinish()
    assert.equal(row.actionInset(), width)
    assert.deepEqual(row.durations, [256])
  }
})

test('ready at mount (cached, local or skeleton handoff) and disabled motion are immediate', () => {
  for (const row of [mount(true), mount(false, true)]) {
    row.ready = true
    row.updateActions()
    assert.equal(row.showLibrary, true)
    assert.equal(row.actionInset(), 88)
    assert.equal(row.entryEffect(), identity)
    assert.deepEqual(row.durations, [])
  }
})

test('switching work or source, returning and leaving do not replay a pending reveal', () => {
  for (const change of [{ workId: 'b' }, { sourceId: 'other' }, { foreground: false }, null]) {
    const row = mount(false)
    if (change) Object.assign(row, change)
    else row.aboutToDisappear()
    row.ready = true
    row.updateActions()
    assert.equal(row.showLibrary, true)
    assert.equal(row.actionInset(), 88)
    assert.equal(row.entryEffect(), identity)
    assert.deepEqual(row.durations, [])
  }
})

test('late callbacks cannot move the replacement row or undo a switch to motion off', () => {
  for (const change of [{ workId: 'b', ready: false }, { motionOff: true }, { foreground: false }]) {
    const row = mount(false)
    row.ready = true
    row.updateActions()
    const old = row.animator
    old.onFrame(0.4)
    Object.assign(row, change)
    row.updateActions()
    old.onFrame(0.9)
    old.onFinish()
    assert.equal(row.actionInset(), row.ready ? 88 : 0)
    assert.equal(row.showLibrary, row.ready)
    assert.equal(row.entryEffect(), identity)
  }
})
