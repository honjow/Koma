const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const ts = require(process.env.KOMA_TYPESCRIPT ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/MangaDetailPage.ets'), 'utf8')
  .replace(/\bstruct /g, 'class ')
const tree = ts.createSourceFile('page.ts', source, ts.ScriptTarget.Latest, true)
const owner = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'MangaDetailPage')
const methods = ['measureChapterRect', 'onChapterScroll', 'restoreChapterPosition']
  .map(name => owner.members.find(node => node.name?.getText(tree) === name).getText(tree)).join('\n')
const output = {}
const logs = []
vm.runInNewContext(ts.transpileModule(`export class Page { ${methods} }`, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
}).outputText, { exports: output, DiagnosticLogger: { warn: (...args) => logs.push(args) },
  DETAIL_POSITION_TOLERANCE: 1, DETAIL_POSITION_SETTLE_FRAMES: 3,
  DetailBodyAfterFrame: class { constructor(callback) { this.callback = callback } }, ScrollAlign: { START: 'start' } })

test('chapter measurement failure preserves the last position and retries during reflow', () => {
  const page = new output.Page(), frames = [], scrolls = []
  let failing = false
  const scroller = { currentOffset: () => ({ yOffset: 10 }),
    getItemRectInGroup: () => { if (failing) throw Error('not laid out'); return { y: 30, height: 40 } },
    scrollBy: (...args) => scrolls.push(args), scrollToItemInGroup: () => assert.fail('failure must not jump') }
  Object.assign(page, { usesDetailPanes: false, chapterScrolling: true, visibleChapterIndex: 0,
    chrome: { displayedChapters: [{ id: 'chapter' }] }, detailScroller: scroller,
    chapterGroupIndex: () => 0, detailReflowGeneration: 1, detailViewportHeight: 200,
    getUIContext: () => ({ postFrameCallback: frame => frames.push(frame.callback) }) })
  page.onChapterScroll(false)
  const saved = page.chapterPosition
  assert.equal(saved.chapterId, 'chapter')
  assert.equal(saved.y, 30)
  failing = true
  page.onChapterScroll(false)
  page.onChapterScroll(false)
  assert.equal(page.chapterPosition, saved)
  assert.equal(logs.length, 1)
  page.chapterToRestore = saved
  page.restoreChapterPosition()
  assert.equal(page.chapterToRestore, saved)
  failing = false
  frames.shift()()
  frames.shift()()
  assert.equal(page.chapterToRestore, undefined)
  assert.equal(page.chapterPosition.chapterId, 'chapter')
  assert.equal(page.chapterPosition.y, 30)
  assert.equal(scrolls.length, 0)
  failing = true
  page.onChapterScroll(false)
  assert.equal(logs.length, 2)
})
