const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

function load(available, uiMaterial, state = { materialLevel: 'adaptive' }) {
  const cache = new Map()
  function evaluate(name) {
    if (cache.has(name)) return cache.get(name)
    if (name === '@kit.ArkUI') return { uiMaterial }
    if (name === '@kit.UIDesignKit') return {}
    if (name === '../state/AppearanceState') return { connectAppearanceState: () => state }
    if (name === './ThemeConstants') return { ThemeConstants: { POPUP_FILL: 'translucent' } }
    if (name === '../diagnostics/DiagnosticLogger') return { DiagnosticLogger: { warn: () => {} } }
    if (name === '@kit.BasicServicesKit') return { deviceInfo: { apiAvailable: version => {
      assert.equal(version, '26.0.0')
      return available
    } } }
    const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/theme', name + '.ets'), 'utf8')
    const js = ts.transpileModule(source, {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
    }).outputText
    const exports = {}
    new Function('exports', 'require', 'Color', 'BlurStyle', '$r', js)(
      exports, evaluate, { Transparent: 'transparent' }, { NONE: 'none' }, key => key)
    cache.set(name, exports)
    return exports
  }
  return evaluate('./KomaPopupOptions')
}

test('API23 startup never reads the absent material enum for menus, context menus or sheets', () => {
  // The four AGC crash logs have ImmersiveStyle undefined. Also reject any
  // namespace read, proving the guard happens before evaluating the new API.
  const api = load(false, new Proxy({}, { get: () => { throw Error('API26 namespace accessed') } }))
  const menu = { placement: 'bottom', offset: { x: 1, y: 2 } }
  const context = { responseType: 'long-press' }
  const sheet = { height: 480, onDisappear: () => {} }
  assert.equal(api.komaMenuOptions(menu), menu)
  assert.equal(api.komaContextMenuOptions(context), context)
  assert.equal(api.komaSheetOptions(sheet), sheet)
  assert.equal(menu.systemMaterial, undefined)
  assert.equal(context.systemMaterial, undefined)
  assert.equal(sheet.systemMaterial, undefined)
  assert.deepEqual(menu.offset, { x: 1, y: 2 })
  assert.equal(sheet.height, 480)
  assert.equal(api.komaModalContentBackground('original-surface'), 'original-surface')
})

test('API26 keeps the adopted thick menus and ultra-thick sheets', () => {
  const api = load(true, { Material: { empty: {} }, ImmersiveStyle: { THICK: 3, ULTRA_THICK: 4 },
    ImmersiveMaterial: class { constructor(options) { this.style = options.style } } })
  assert.equal(api.komaMenuOptions().systemMaterial.style, 3)
  assert.equal(api.komaContextMenuOptions().systemMaterial.style, 3)
  assert.equal(api.komaSheetOptions({}).systemMaterial.style, 4)
  assert.equal(api.komaModalContentBackground('original-surface'), 'transparent')
})

test('a live level change preserves translucent light menus and explicitly cancels inherited glass only when off', () => {
  const state = { materialLevel: 'light' }
  const empty = {}
  const api = load(true, { Material: { empty }, ImmersiveStyle: { THICK: 3, ULTRA_THICK: 4 },
    ImmersiveMaterial: class { constructor(options) { Object.assign(this, options) } } }, state)
  const light = api.komaMenuOptions().systemMaterial
  assert.equal(light.style, 3)
  assert.equal(light.applyShadow, false)
  assert.equal(api.komaModalContentBackground('card'), 'transparent')
  state.materialLevel = 'off'
  for (const popup of [api.komaMenuOptions(), api.komaContextMenuOptions(), api.komaSheetOptions({}),
    api.komaToastOptions({ message: 'saved' })]) assert.equal(popup.systemMaterial, empty)
  assert.equal(api.komaDialogMaterial(), empty)
  assert.equal(api.komaLoadingDialogMaterial(), empty)
  // Turning blur off still leaves the sheet's translucent backdrop visible.
  // Painting an opaque root here would cover both it and the original content.
  const sheet = api.komaSheetOptions({})
  assert.equal(sheet.blurStyle, 'none')
  assert.equal(sheet.backgroundColor, 'translucent')
  assert.equal(api.komaModalContentBackground('card'), 'transparent')
  assert.equal(api.komaMenuOptions({ backgroundColor: '#B3000000' }).backgroundColor, '#B3000000')
  state.materialLevel = 'adaptive'
  assert.equal(api.komaSheetOptions({}).systemMaterial.style, 4)
  assert.equal(api.komaLoadingDialogMaterial(), undefined)
})
