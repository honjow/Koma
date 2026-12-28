const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

const hds = {
  MaterialType: { NONE: 0, ADAPTIVE: 100, IMMERSIVE: 101 },
  MaterialLevel: { GENTLE: 1, SMOOTH: 2, ADAPTIVE: 10 },
  getSystemMaterialTypes: () => [101],
}

function load(available, uiMaterial, state = { materialLevel: 'adaptive' }, hdsMaterial = hds) {
  const cache = new Map()
  function evaluate(name) {
    if (cache.has(name)) return cache.get(name)
    if (name === '@kit.ArkUI') return { uiMaterial, uiAppearance: {
      DarkMode: { ALWAYS_DARK: 1 }, getDarkMode: () => 0
    } }
    if (name === '@kit.AbilityKit') return { ConfigurationConstant: { ColorMode: {
      COLOR_MODE_DARK: 0, COLOR_MODE_LIGHT: 1, COLOR_MODE_NOT_SET: -1
    } } }
    if (name === '@kit.UIDesignKit') return { hdsMaterial }
    if (name === '../state/AppearanceState') return { connectAppearanceState: () => state }
    if (name === './ThemeConstants') return { ThemeConstants: { POPUP_FILL: 'translucent', TEXT_PRIMARY: 'app-ink' } }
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
    new Function('exports', 'require', 'Color', 'BlurStyle', '$r', 'AnchoredColorMode', 'ThemeColorMode', js)(
      exports, evaluate, { Transparent: 'transparent' }, { NONE: 'none', COMPONENT_REGULAR: 'frost' }, key => key,
      available ? { FOLLOW_TARGET: 'target' } : undefined, { DARK: 'dark', LIGHT: 'light' })
    cache.set(name, exports)
    return exports
  }
  return { ...evaluate('./KomaPopupOptions'), ...evaluate('./KomaMaterial') }
}

test('the device preset follows the system material tier and falls back safely when unavailable', () => {
  const native = { Material: { empty: {} }, MaterialLevel: { EXQUISITE: 0, GENTLE: 1, SMOOTH: 2 } }
  for (const [tier, expected] of [[0, 'adaptive'], [1, 'off'], [2, 'off'], [99, 'adaptive']]) {
    const api = load(true, { ...native, getGlobalMaterialLevel: () => tier })
    assert.equal(api.komaDeviceMaterialPreset(), expected)
  }
  const unavailable = load(true, { ...native, getGlobalMaterialLevel() { throw Error('unavailable') } })
  assert.equal(unavailable.komaDeviceMaterialPreset(), 'adaptive')
})

test('light keeps HDS glass and softens the shelf and search material before off removes blur', () => {
  const state = { materialLevel: 'adaptive' }
  const empty = {}
  const style = { ULTRA_THIN: 0, THIN: 1, REGULAR: 2 }
  const native = { Material: { empty }, ImmersiveStyle: style, isImmersiveMaterialSupported: () => true,
    MaterialLevel: { EXQUISITE: 0, GENTLE: 1, SMOOTH: 2 }, getGlobalMaterialLevel: () => 0,
    ImmersiveMaterial: class { constructor(options) { Object.assign(this, options) } } }
  const api = load(true, native, state)
  assert.equal(api.komaHdsMaterial().materialLevel, hds.MaterialLevel.ADAPTIVE)
  assert.equal(api.komaShelfChipMaterial().style, style.THIN)
  state.materialLevel = 'light'
  assert.equal(api.komaHdsMaterial().materialLevel, hds.MaterialLevel.GENTLE)
  const chip = api.komaShelfChipMaterial()
  assert.equal(chip.style, style.REGULAR)
  assert.equal(chip.colorInvert, true)
  assert.equal(chip.applyShadow, false)
  assert.equal(api.komaShelfChipMaterial('accent').materialColor, 'accent')
  assert.equal(api.komaGlass({ style: style.ULTRA_THIN }).style, style.THIN)
  const low = load(true, { ...native, getGlobalMaterialLevel: () => native.MaterialLevel.SMOOTH }, state)
  assert.equal(low.komaHdsMaterial().materialLevel, hds.MaterialLevel.SMOOTH)
  state.materialLevel = 'off'
  assert.equal(api.komaHdsMaterial().materialType, hds.MaterialType.NONE)
  assert.equal(api.komaShelfChipMaterial(), undefined)
  assert.equal(api.komaGlass({ style: style.THIN }), empty)
  state.materialLevel = 'adaptive'
  assert.equal(api.komaShelfChipMaterial().style, style.THIN)
})

test('API23 startup never reads the absent material enum for menus, context menus or sheets', () => {
  // The four AGC crash logs have ImmersiveStyle undefined. Also reject any
  // namespace read, proving the guard happens before evaluating the new API.
  const state = { materialLevel: 'adaptive' }
  const noArkMaterial = new Proxy({}, { get: () => { throw Error('API26 namespace accessed') } })
  const api = load(false, noArkMaterial, state)
  assert.equal(api.komaDeviceMaterialPreset(), 'adaptive')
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
  state.materialLevel = 'light'
  assert.equal(api.komaHdsMaterial().materialLevel, hds.MaterialLevel.GENTLE)
  assert.equal(api.komaSheetOptions(sheet).blurStyle, 'frost')
  assert.equal(api.komaAlertOptions({}).backgroundBlurStyle, 'frost')
  assert.equal(api.komaModalContentBackground('card'), 'transparent')
  const basic = load(false, noArkMaterial, state, { ...hds, getSystemMaterialTypes: () => [] })
  assert.equal(basic.komaHdsMaterial().materialLevel, hds.MaterialLevel.SMOOTH)
  state.materialLevel = 'off'
  assert.equal(api.komaLoadingDialogOptions({}).backgroundColor, 'translucent')
  assert.equal(api.komaAlertOptions({}).backgroundBlurStyle, 'none')
})

test('reader foreground and frosting follow the anchored theme with system fallback', () => {
  const state = { materialLevel: 'adaptive', colorMode: 0 }
  const material = { Material: { empty: {} }, ImmersiveStyle: { THICK: 'thick' },
    ImmersiveMaterial: class {} }
  const api = load(true, material, state)
  assert.equal(api.komaReaderMenuTextColor(), '#F1F3F1')
  assert.equal(api.komaReaderMenuOptions().colorMode, 'target')
  state.materialLevel = 'light'
  assert.equal(api.komaReaderMenuOptions().backgroundBlurStyleOptions.colorMode, 'dark')
  assert.equal(api.komaReaderContextMenuOptions().backgroundBlurStyleOptions.colorMode, 'dark')
  state.colorMode = 1
  assert.equal(api.komaReaderMenuTextColor(), '#181A18')
  assert.equal(api.komaReaderMenuOptions().backgroundBlurStyleOptions.colorMode, 'light')
  state.colorMode = -1
  assert.equal(api.komaReaderMenuTextColor(), '#181A18')
  state.materialLevel = 'off'
  assert.equal(api.komaReaderMenuTextColor(), 'app-ink')
  assert.equal(api.komaReaderMenuOptions().backgroundColor, 'translucent')
})

test('API26 keeps the adopted thick menus and ultra-thick sheets', () => {
  const api = load(true, { Material: { empty: {} }, ImmersiveStyle: { THICK: 3, ULTRA_THICK: 4 },
    ImmersiveMaterial: class { constructor(options) { this.style = options.style } } })
  assert.equal(api.komaMenuOptions().systemMaterial.style, 3)
  assert.equal(api.komaContextMenuOptions().systemMaterial.style, 3)
  assert.equal(api.komaSheetOptions({}).systemMaterial.style, 4)
  assert.equal(api.komaModalContentBackground('original-surface'), 'transparent')
})

test('light uses ordinary system blur for popups, off keeps only the translucent fill, adaptive restores glass', () => {
  const state = { materialLevel: 'light' }
  const empty = {}
  const api = load(true, { Material: { empty }, ImmersiveStyle: { THICK: 3, ULTRA_THICK: 4 },
    ImmersiveMaterial: class { constructor(options) { Object.assign(this, options) } } }, state)
  // The user chose ordinary frosted surfaces for all three popup families on 2026-12-16.
  // Keeping THICK and just disabling shadows was still drawing immersive glass.
  const dialogs = [api.komaAlertOptions, api.komaCustomDialogOptions, api.komaPromptDialogOptions,
    api.komaLoadingDialogOptions, api.komaTextPickerOptions, api.komaDatePickerOptions]
  const menu = { placement: 'bottom' }
  const sheet = { height: 480, onDisappear: () => {} }
  const dismiss = () => {}
  const info = { onDidDisappear: dismiss }
  const surfaces = () => {
    api.applyKomaInformationDialogSurface(info)
    return [api.komaMenuOptions(menu), api.komaContextMenuOptions(), info, ...dialogs.map(resolve => resolve({}))]
  }
  for (const surface of surfaces()) {
    assert.equal(surface.systemMaterial, empty)
    assert.equal(surface.backgroundBlurStyle, 'frost')
    assert.equal(surface.backgroundColor, undefined)
  }
  assert.equal(api.komaSheetOptions(sheet).blurStyle, 'frost')
  assert.equal(sheet.systemMaterial, empty)
  // On the Mate 60 Pro an unspecified sheet fill was opaque (#FFF1F3F5).
  // Even with regular blur, the colored covers disappeared behind a white panel.
  assert.equal(sheet.backgroundColor, 'transparent')
  assert.equal(api.komaModalContentBackground('card'), 'transparent')
  state.materialLevel = 'off'
  for (const surface of surfaces()) {
    assert.equal(surface.systemMaterial, empty)
    assert.equal(surface.backgroundBlurStyle, 'none')
    assert.equal(surface.backgroundColor, 'translucent')
  }
  assert.equal(api.komaToastOptions({ message: 'saved' }).systemMaterial, empty)
  // Turning blur off still leaves the sheet's translucent backdrop visible.
  // Painting an opaque root here would cover both it and the original content.
  assert.equal(api.komaSheetOptions(sheet).systemMaterial, empty)
  assert.equal(sheet.blurStyle, 'none')
  assert.equal(sheet.backgroundColor, 'translucent')
  assert.equal(api.komaModalContentBackground('card'), 'transparent')
  assert.equal(api.komaMenuOptions({ backgroundColor: '#B3000000' }).backgroundColor, '#B3000000')
  state.materialLevel = 'light'
  assert.equal(api.komaSheetOptions(sheet).backgroundColor, 'transparent')
  assert.equal(api.komaMenuOptions(menu).backgroundColor, undefined)
  state.materialLevel = 'adaptive'
  assert.equal(api.komaSheetOptions(sheet).systemMaterial.style, 4)
  assert.equal(sheet.blurStyle, undefined)
  assert.equal(sheet.backgroundColor, undefined)
  assert.equal(api.komaMenuOptions(menu).systemMaterial.style, 3)
  assert.equal(menu.backgroundBlurStyle, undefined)
  assert.equal(api.komaAlertOptions({}).systemMaterial.style, 3)
  assert.equal(api.komaLoadingDialogOptions({}).systemMaterial, undefined)
  api.applyKomaInformationDialogSurface(info)
  assert.equal(info.systemMaterial, undefined)
  assert.equal(info.backgroundBlurStyle, undefined)
  assert.equal(info.backgroundColor, undefined)
  assert.equal(info.onDidDisappear, dismiss)
})
