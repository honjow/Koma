const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const vm = require('node:vm')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

const reason = { SLIDE_DOWN: 0, PRESS_BACK: 1 }

function managedSheet() {
  const input = fs.readFileSync(new URL('../entry/src/main/ets/components/KomaManagedSheet.ets',
    `file://${__filename}`), 'utf8')
  // Leave out the ArkUI build DSL. Exercise the real owner and native callbacks.
  const source = (input.slice(0, input.indexOf('  build() {')) + '}')
    .replace(/^import .*\n/gm, '').replace('export struct', 'export class')
    .replace(/^\s*@Monitor\([^\n]+\)/gm, '')
    .replace(/@(ComponentV2|ObservedV2|Trace|Require|Param|Event|BuilderParam|Local)\s*/g, '')
  const exports = {}
  vm.runInNewContext(ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS },
  }).outputText, { exports, DismissReason: reason, komaSheetOptions: options => options })
  const owner = new exports.KomaManagedSheet()
  owner.presentation = exports.createKomaSheetPresentation()
  owner.options = {}
  const calls = { springBack: 0, dismiss: 0, closed: 0 }
  owner.onClosed = () => { calls.closed++ }
  const open = () => {
    owner.presentation.open()
    owner.applyRequest()
    const callbacks = { ...owner.sheetOptions() }
    callbacks.onWillAppear()
    return callbacks
  }
  return { owner, calls, open,
    spring: { springBack: () => { calls.springBack++ } },
    dismiss: { reason: reason.SLIDE_DOWN, dismiss: () => { calls.dismiss++ } } }
}

test('an accepted drag never springs back and closes this presentation exactly once', () => {
  const sheet = managedSheet()
  const callbacks = sheet.open()
  callbacks.onWillSpringBackWhenDismiss(sheet.spring)
  callbacks.onWillDismiss(sheet.dismiss)
  callbacks.onWillSpringBackWhenDismiss(sheet.spring)
  callbacks.onWillDismiss(sheet.dismiss)
  sheet.owner.presentation.requestClose()
  assert.equal(sheet.owner.shown, true, 'native dismissal does not issue a second binding update')
  assert.equal(sheet.owner.presentation.canOpen, false)
  callbacks.onDisappear()
  const next = sheet.open()
  callbacks.onWillDismiss(sheet.dismiss)
  callbacks.onDisappear()
  assert.equal(sheet.owner.presentation.isOpen, true)
  next.onDisappear()
  assert.deepEqual(sheet.calls, { springBack: 0, dismiss: 1, closed: 2 })
})

test('a vetoed drag springs back and child Back does not dismiss its parent', () => {
  const sheet = managedSheet()
  const callbacks = sheet.open()
  sheet.owner.canDismiss = () => false
  callbacks.onWillSpringBackWhenDismiss(sheet.spring)
  callbacks.onWillDismiss(sheet.dismiss)
  assert.equal(sheet.owner.presentation.isOpen, true)
  sheet.owner.canDismiss = () => true
  sheet.owner.onBack = () => true
  callbacks.onWillDismiss({ ...sheet.dismiss, reason: reason.PRESS_BACK })
  assert.equal(sheet.owner.presentation.isOpen, true)
  assert.deepEqual(sheet.calls, { springBack: 1, dismiss: 0, closed: 0 })
})
