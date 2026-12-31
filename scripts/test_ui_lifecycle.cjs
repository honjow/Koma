const test = require('node:test')
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { resolve } = require('node:path')
const ts = require(process.env.KOMA_TYPESCRIPT_PATH ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

// Run the actual component callbacks without the ArkUI build DSL.
function component(file, name, ports = {}) {
  const text = readFileSync(resolve(__dirname, '../entry/src/main/ets', file + '.ets'), 'utf8')
    .replace(/\bstruct /g, 'class ').replace(/@\w+(?:\([^)]*\))?\s*/g, '')
  const source = ts.createSourceFile('view.ts', text, ts.ScriptTarget.Latest, true)
  const types = source.statements.filter(n => ts.isClassDeclaration(n) &&
    (n.name.text === name || n.name.text === 'ReaderBatteryEvents'))
  const code = types.map(c => 'class ' + c.name.text + '{\n' + c.members.filter(m => m.name?.text !== 'build')
    .map(m => m.getText(source)).join('\n') + '\n}').join('\n')
  const js = ts.transpileModule(code, { compilerOptions: { target: ts.ScriptTarget.ES2022 } }).outputText
  return new Function(...Object.keys(ports), js + '\nreturn ' + name)(...Object.values(ports))
}

test('leaving during battery subscription releases only the view and later readers reuse the event', async () => {
  let complete, changed, subscriptions = 0, unsubscriptions = 0, reads = 0
  const View = component('readerLab/ReaderCornerIndicators', 'ReaderCornerIndicators', {
    connectLayoutSafeArea: () => ({}), display: { off() {} },
    batteryInfo: { get batterySOC() { return ++reads } },
    commonEventManager: {
      Support: {}, createSubscriber: async () => ({}), unsubscribe() { unsubscriptions++ },
      subscribeToEvent(_, listener) {
        subscriptions++
        changed = listener
        return new Promise(resolve => { complete = resolve })
      },
    },
  })
  const first = new View()
  first.showBattery = true
  first.refreshBatterySubscription()
  await Promise.resolve()
  first.aboutToDisappear()
  complete()
  await Promise.resolve()
  changed()
  assert.equal(unsubscriptions, 0)
  assert.equal(reads, 1)
  const next = new View()
  next.showBattery = true
  next.refreshBatterySubscription()
  changed()
  assert.equal(first.charge, 1)
  assert.equal(next.charge, 3)
  next.showBattery = false
  next.refreshBatterySubscription()
  changed()
  assert.equal(reads, 3)
  assert.equal(subscriptions, 1)
})

test('battery setup recovers after a failed attempt and coalesces overlapping readers', async () => {
  let attempts = 0, changed, level = 61
  const View = component('readerLab/ReaderCornerIndicators', 'ReaderCornerIndicators', {
    connectLayoutSafeArea: () => ({}), display: { off() {} },
    batteryInfo: { get batterySOC() { return level } },
    commonEventManager: {
      Support: {}, async createSubscriber() {
        if (++attempts === 1) throw Error('service unavailable')
        return {}
      },
      async subscribeToEvent(_, listener) { changed = listener },
    },
  })
  const a = new View(), b = new View()
  a.showBattery = b.showBattery = true
  a.refreshBatterySubscription()
  await Promise.resolve()
  assert.equal(a.charge, 61)
  b.refreshBatterySubscription()
  a.refreshBatterySubscription()
  await Promise.resolve()
  level = 60
  changed()
  assert.equal(attempts, 2)
  assert.deepEqual([a.charge, b.charge], [60, 60])
  b.aboutToDisappear()
  level = 59
  changed()
  assert.deepEqual([a.charge, b.charge], [59, 60])
})

test('a delayed search focus belongs only to the live auto-focus request', t => {
  t.mock.timers.enable({ apis: ['setTimeout'] })
  let requests = 0
  const Field = component('components/KomaSearchField', 'KomaSearchField', { komaSearchFieldSeq: 0 })
  const field = new Field()
  field.getUIContext = () => ({ getFocusController: () => ({ requestFocus: () => requests++ }) })
  field.autoFocus = true
  field.aboutToAppear()
  field.aboutToDisappear()
  t.mock.timers.tick(80)
  assert.equal(requests, 0)
  field.aboutToAppear()
  field.autoFocus = false
  field.onAutoFocusChange()
  t.mock.timers.tick(80)
  assert.equal(requests, 0)
  field.autoFocus = true
  field.onAutoFocusChange()
  field.onAutoFocusChange()
  t.mock.timers.tick(79)
  assert.equal(requests, 0)
  t.mock.timers.tick(1)
  assert.equal(requests, 1)
  field.getUIContext = () => { throw new Error('window gone') }
  field.onAutoFocusChange()
  t.mock.timers.tick(80)
  assert.equal(requests, 1)
})

test('a list drag cancels its pending focus and dismisses only its own input', t => {
  t.mock.timers.enable({ apis: ['setTimeout'] })
  const source = readFileSync(resolve(__dirname, '../entry/src/main/ets/state/ScrollInputFocus.ets'), 'utf8')
  const api = {}
  new Function('exports', ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
  }).outputText)(api)
  let clears = 0, requests = 0
  const ui = { getFocusController: () => ({ clearFocus: () => clears++, requestFocus: () => requests++ }) }
  const Field = component('components/KomaSearchField', 'KomaSearchField', { komaSearchFieldSeq: 0 })
  const field = new Field()
  field.getUIContext = () => ui
  field.autoFocus = true
  field.titleSearch = { searchFocused: false, dragRevision: 0 }
  field.aboutToAppear()
  api.dismissInputOnDrag(ui, field.titleSearch)
  t.mock.timers.tick(80)
  assert.equal(requests, 0)
  assert.equal(clears, 0)
  field.titleSearch.searchFocused = true
  const form = new api.FormInputFocus()
  api.dismissInputOnDrag(ui, undefined, form)
  assert.equal(clears, 0)
  api.dismissInputOnDrag(ui, field.titleSearch)
  assert.equal(clears, 1)
  form.focus('first')
  form.focus('second')
  form.blur('first')
  api.dismissInputOnDrag(ui, undefined, form)
  form.blur('second')
  api.dismissInputOnDrag(ui, undefined, form)
  assert.equal(clears, 2)
})

test('missing layout children respect minimums and the next populated layout measures normally', () => {
  const List = component('components/ui/ListDisclosureContent', 'ListDisclosureContent')
  const Title = component('components/MangaDetailHeader', 'MangaDetailHeaderText', {
    ThemeConstants: { SPACE_SM: 8, FONT_SIZE_H2: 24 }, FontWeight: { Bold: 700 },
    DETAIL_COVER_HEIGHT: 148, DETAIL_TITLE_MIN_FONT_SIZE: 20, DETAIL_TITLE_PREFERRED_LINES: 2,
  })
  const list = new List(), title = new Title()
  const bounds = { minWidth: 30, minHeight: 5, maxWidth: 200, maxHeight: 200 }
  const placed = []
  const child = { measure: () => ({ width: 180, height: 20 }), layout: p => placed.push(p) }
  for (const view of [list, title]) {
    assert.deepEqual(view.onMeasureSize({}, [], bounds), { width: 30, height: 5 })
    view.onPlaceChildren({}, [], bounds)
  }
  list.progress = 0.5
  list.heightBudget = 16
  assert.deepEqual(list.onMeasureSize({}, [child], bounds), { width: 180, height: 8 })
  title.getUIContext = () => ({ getMeasureUtils: () => ({ measureTextSize: () => ({ height: 20 }) }), px2vp: v => v })
  assert.deepEqual(title.onMeasureSize({}, [child], bounds), { width: 180, height: 20 })
  assert.deepEqual(title.onMeasureSize({}, [child, child], bounds), { width: 180, height: 48 })
  title.onPlaceChildren({}, [child, child], bounds)
  assert.deepEqual(placed, [{ x: 0, y: 0 }, { x: 0, y: 28 }])
})
