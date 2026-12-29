// Executes the real ArkTS chapter-order review module through the same
// TypeScript-to-CommonJS loader style as test_chapter_display_order.cjs.
const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const base = path.join(__dirname, '../entry/src/main/ets')

function loadModel(relativePath, deps) {
  const source = fs.readFileSync(path.join(base, relativePath), 'utf8')
  const js = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText
  const exported = {}
  new Function('exports', 'require', js)(exported, id => {
    if (Object.prototype.hasOwnProperty.call(deps, id)) return deps[id]
    throw new Error(`Unexpected runtime dependency ${id} in ${relativePath}`)
  })
  return exported
}

const sortOrder = loadModel('model/ChapterSortOrder.ets', {})
const reading = loadModel('model/ReaderChapterSequence.ets', { './ChapterSortOrder': sortOrder })
const tidy = loadModel('model/ChapterOrderTidy.ets', { './ReaderChapterSequence': reading })

function chapter(id, title, readingGroup, readingOrder, extra = {}) {
  return { id, title, readingGroup, readingOrder, continuationEligible: true, ...extra }
}

function proposal(snapshot, operations, extra = {}) {
  return {
    protocolVersion: tidy.CHAPTER_ORDER_PROTOCOL_VERSION,
    snapshotId: snapshot.snapshotId,
    generation: snapshot.generation,
    operations,
    ...extra,
  }
}

function assertRejected(snapshot, candidate, expectedCode) {
  const before = JSON.stringify(snapshot)
  const preview = tidy.previewChapterOrderProposal(snapshot, candidate)
  assert.equal(preview.accepted, false)
  assert.ok(preview.errors.some(error => error.code === expectedCode),
    `expected ${expectedCode}, got ${preview.errors.map(error => error.code).join(',')}`)
  assert.deepEqual(preview.suggestedIds, snapshot.originalIds)
  assert.deepEqual(preview.moves, [])
  assert.deepEqual(preview.affected, [])
  assert.equal(preview.changed, false)
  assert.equal(JSON.stringify(snapshot), before)
  return preview
}

test('local detection reports in-group numerical and edition evidence without reordering or deduplicating', () => {
  assert.equal(tidy.classifyChapterTitle('第16话番外').family, 'extra')
  const rows = Object.freeze([
    chapter('a1', '第1话', 'main', 0),
    chapter('a3', '第3话', 'main', 1),
    chapter('a2', '第2话', 'main', 2),
    chapter('preview', '第2话 试看版', 'main', 3),
    chapter('dup', '第2话', 'main', 4),
    chapter('other', '第9话', 'other', 0),
    chapter('b1', '第10话', 'main', 5),
  ])
  const snapshot = tidy.createChapterOrderSnapshot(rows)
  assert.deepEqual(snapshot.originalIds, ['a1', 'a3', 'a2', 'preview', 'dup', 'other', 'b1'])
  const analysis = tidy.detectChapterOrderIssues(snapshot)
  const backward = analysis.findings.filter(item => item.kind === 'backwardJump')
  assert.equal(backward.length, 1)
  assert.equal(backward[0].fromId, 'a3')
  assert.equal(backward[0].toId, 'a2')
  const sameTitle = analysis.findings.find(item => item.kind === 'sameTitleMultipleIds' && item.title === '第2话')
  assert.deepEqual(sameTitle.ids, ['a2', 'dup'])
  assert.ok(analysis.findings.some(item => item.kind === 'mixedEdition' &&
    item.fromId === 'a2' && item.toId === 'preview'))
  assert.equal(analysis.sameNumberDifferentEditionCount, 1)
  assert.equal(analysis.zeroChangeRecommended, false)
  assert.deepEqual(rows.map(item => item.id), ['a1', 'a3', 'a2', 'preview', 'dup', 'other', 'b1'])

  const duplicateRows = Object.freeze([
    chapter('twoA', '134话', 'main', 0),
    chapter('twoB', '134话', 'main', 1),
  ])
  const duplicates = tidy.createChapterOrderSnapshot(duplicateRows)
  const duplicatesAnalysis = tidy.detectChapterOrderIssues(duplicates)
  assert.equal(duplicatesAnalysis.backwardJumpCount, 0)
  assert.equal(duplicatesAnalysis.sameTitleMultipleIdsCount, 1)
  assert.equal(duplicatesAnalysis.zeroChangeRecommended, true)
  assert.deepEqual(duplicates.originalIds, ['twoA', 'twoB'])
})

test('accepted local move previews exact IDs, keeps fields and separates picker from continuation neighbours', () => {
  const rows = Object.freeze([
    Object.freeze(chapter('m1', '第1话', 'main', 0, { chapterNumber: 1 })),
    Object.freeze(chapter('m2', '第2话', 'main', 1, { chapterNumber: 2 })),
    Object.freeze(chapter('o1', '第1话', 'other', 0, { chapterNumber: 1 })),
  ])
  const snapshot = tidy.createChapterOrderSnapshot(rows)
  const preview = tidy.previewChapterOrderProposal(snapshot, proposal(snapshot, [
    { op: 'moveBlock', ids: ['m1'], after: 'm2', reason: 'local preview' },
  ]))
  assert.equal(preview.accepted, true)
  assert.deepEqual(preview.originalIds, ['m1', 'm2', 'o1'])
  assert.deepEqual(preview.suggestedIds, ['m2', 'm1', 'o1'])
  assert.equal(preview.changed, true)
  assert.equal(preview.zeroChange, false)
  assert.deepEqual(preview.moves.map(move => move.ids), [['m1']])
  assert.deepEqual(preview.moves[0].shifted.map(item => [item.id, item.oldIndex, item.newIndex]), [['m2', 1, 0]])
  assert.deepEqual(preview.moves[0].moved[0], {
    id: 'm1', title: '第1话', oldIndex: 0, newIndex: 1, readingGroup: 'main', readingOrder: 0,
  })
  const originalById = new Map(preview.originalItems.map(item => [item.id, item]))
  for (const item of preview.suggestedItems) {
    const original = originalById.get(item.id)
    assert.equal(item.readingGroup, original.readingGroup)
    assert.equal(item.readingOrder, original.readingOrder)
    assert.equal(item.continuationEligible, original.continuationEligible)
    assert.equal(item.title, original.title)
  }
  assert.deepEqual(preview.suggestedItems.map(item => item.id), ['m2', 'm1', 'o1'])
  const moved = preview.affected.find(item => item.id === 'm1')
  assert.deepEqual(moved.before, {
    pickerPrev: undefined, pickerNext: 'm2', continuationPrev: undefined, continuationNext: 'm2',
  })
  assert.deepEqual(moved.after, {
    pickerPrev: 'm2', pickerNext: 'o1', continuationPrev: 'm2', continuationNext: undefined,
  })
  assert.ok(preview.affected.some(item => item.id === 'm2'))
  const otherGroup = preview.affected.find(item => item.id === 'o1')
  assert.equal(otherGroup.before.pickerPrev, 'm2')
  assert.equal(otherGroup.after.pickerPrev, 'm1')
  assert.equal(otherGroup.before.continuationPrev, undefined)
  assert.equal(otherGroup.after.continuationPrev, undefined)

  const zero = tidy.previewChapterOrderProposal(snapshot, proposal(snapshot, []))
  assert.equal(zero.accepted, true)
  assert.equal(zero.zeroChange, true)
  assert.equal(zero.changed, false)
  assert.deepEqual(zero.suggestedIds, snapshot.originalIds)
  assert.deepEqual(zero.moves, [])
  assert.deepEqual(zero.affected, [])
  const alreadyAdjacent = tidy.previewChapterOrderProposal(snapshot, proposal(snapshot, [
    { op: 'moveBlock', ids: ['m2'], after: 'm1' },
  ]))
  assert.equal(alreadyAdjacent.zeroChange, true)
  assert.deepEqual(alreadyAdjacent.moves, [])
  assert.deepEqual(rows.map(item => item.id), ['m1', 'm2', 'o1'])
})

test('rejections are atomic and cover stale, identity, incomplete, structural and permission bounds', () => {
  const rows = Object.freeze([
    chapter('a1', '第1话', 'main', 0),
    chapter('a2', '第2话', 'main', 1),
    chapter('a3', '第3话', 'main', 2),
    chapter('a4', '第4话', 'main', 3),
    chapter('b1', '第1话', 'other', 0),
  ])
  const snapshot = tidy.createChapterOrderSnapshot(rows)
  const valid = { op: 'moveBlock', ids: ['a3'], after: 'a1' }

  assertRejected(snapshot, { ...proposal(snapshot, [valid]), snapshotId: 'stale' }, 'staleSnapshot')
  assertRejected(snapshot, proposal(snapshot, [{ op: 'moveBlock', ids: ['missing'], after: 'a1' }]), 'unknownId')
  assertRejected(snapshot, proposal(snapshot, [{ op: 'moveBlock', ids: ['a1'], after: 'missing' }]), 'unknownId')
  assertRejected(snapshot, proposal(snapshot, [{ op: 'moveBlock', ids: [], after: 'a1' }]), 'incompleteOperation')
  assertRejected(snapshot, proposal(snapshot, [null]), 'incompleteOperation')
  assertRejected(snapshot, proposal(snapshot, [{ op: 'moveBlock', ids: ['a3'] }]), 'incompleteOperation')
  assertRejected(snapshot, proposal(snapshot, [{ op: 'replaceOrder', ids: ['a1'] }]), 'unsupportedOperation')
  assertRejected(snapshot, proposal(snapshot, [valid, valid]), 'repeatedMove')
  assertRejected(snapshot, proposal(snapshot, [{ op: 'moveBlock', ids: ['a1', 'a2'], after: 'a1' }]), 'cycleDetected')
  assertRejected(snapshot, proposal(snapshot, [{ op: 'moveBlock', ids: ['a1', 'a3'], after: 'a2' }]), 'nonContiguousBlock')
  assertRejected(snapshot, proposal(snapshot, [{ op: 'moveBlock', ids: ['b1'], after: 'a1' }]), 'crossGroupMove')
  assertRejected(snapshot, proposal(snapshot, [{ op: 'moveBlock', ids: ['a1'], after: 'b1' }]), 'crossGroupMove')
  assertRejected(snapshot, proposal(snapshot, [{ op: 'moveBlock', ids: ['a3', 'a3'], after: 'a1' }]), 'duplicateIdInBlock')
  assertRejected(snapshot, proposal(snapshot, [{ op: 'moveBlock', ids: ['a3'], after: 'a1', titleRef: '第3话' }]),
    'titleReferenceUnsupported')

  const duplicateSnapshot = tidy.createChapterOrderSnapshot([
    chapter('dup', '第1话', 'main', 0),
    chapter('dup', '第2话', 'main', 1),
  ])
  assertRejected(duplicateSnapshot, proposal(duplicateSnapshot, [
    { op: 'moveBlock', ids: ['dup'], after: 'dup' },
  ]), 'snapshotDuplicateId')

  const generated = tidy.createChapterOrderSnapshot(rows, { generation: 'resolve-2' })
  assertRejected(generated, { ...proposal(generated, [valid]), generation: 'resolve-1' }, 'staleGeneration')
  assertRejected(generated, { ...proposal(generated, [valid]), generation: undefined }, 'staleGeneration')

  const partial = tidy.createChapterOrderSnapshot(rows, { scope: 'partial' })
  assertRejected(partial, proposal(partial, [valid]), 'partialCatalogUnsupported')

  const manualRows = Object.freeze([
    chapter('m1', '第1话', 'main', 0),
    chapter('m2', '第2话', 'main', 1, { continuationEligible: false }),
    chapter('m3', '第3话', 'main', 2),
  ])
  const manualSnapshot = tidy.createChapterOrderSnapshot(manualRows)
  assertRejected(manualSnapshot, proposal(manualSnapshot, [
    { op: 'moveBlock', ids: ['m2'], after: 'm1' },
  ]), 'manualOnlyImmutable')
  assertRejected(manualSnapshot, proposal(manualSnapshot, [
    { op: 'moveBlock', ids: ['m3'], after: 'm2' },
  ]), 'manualOnlyImmutable')
  assertRejected(manualSnapshot, proposal(manualSnapshot, [
    { op: 'moveBlock', ids: ['m3'], after: 'm1' },
  ]), 'manualOnlyContextChanged')

  const editionRows = Object.freeze([
    chapter('serial144', '第144话', 'main', 0),
    chapter('tank144', '单行本144话', 'main', 1),
    chapter('serial145', '第145话', 'main', 2),
  ])
  const editionSnapshot = tidy.createChapterOrderSnapshot(editionRows)
  assertRejected(editionSnapshot, proposal(editionSnapshot, [
    { op: 'moveBlock', ids: ['tank144'], after: 'serial144' },
  ]), 'crossEditionAnchor')
  assertRejected(editionSnapshot, proposal(editionSnapshot, [
    { op: 'moveBlock', ids: ['tank144'], after: 'serial145' },
  ]), 'crossEditionAnchor')
})

test('a local proposal preserves unrelated picker slots and leaves ambiguous source streams alone', () => {
  const interleaved = tidy.createChapterOrderSnapshot([
    chapter('a1', '第1话', 'main', 0),
    chapter('b1', '第1话', 'other', 0),
    chapter('a2', '第2话', 'main', 1),
  ])
  assertRejected(interleaved, proposal(interleaved, [
    { op: 'moveBlock', ids: ['a1'], after: 'a2' },
  ]), 'interleavedGroup')
  const ambiguous = tidy.createChapterOrderSnapshot([
    chapter('a1', '第1话', 'main', 0),
    chapter('a3', '第3话', 'main', 1),
    chapter('a2', '第2话', 'main', 1),
  ])
  assertRejected(ambiguous, proposal(ambiguous, [
    { op: 'moveBlock', ids: ['a3'], after: 'a2' },
  ]), 'ambiguousReadingSequence')
})

test('a confirmation only projects the unchanged complete work and restores the source on removal', () => {
  const rows = [
    chapter('one', '第1话', 'source-catalog', 0, { chapterNumber: 1 }),
    chapter('three', '第3话', 'source-catalog', 1, { chapterNumber: 3 }),
    chapter('two', '第2话', 'source-catalog', 2, { chapterNumber: 2 }),
    chapter('last', '第4话', 'source-catalog', 3, { chapterNumber: 4 }),
    chapter('manual', '第0话', 'other', 0, { continuationEligible: false }),
  ].reverse()
  const catalog = { sourceId: 'source', workId: 'work', scope: 'complete',
    sourceOrder: 'newest_first', generation: 'resolved-1', chapters: rows }
  const snapshot = tidy.createChapterOrderSnapshot(rows, catalog)
  const draft = proposal(snapshot, [{ op: 'moveBlock', ids: ['three'], after: 'two' }])
  const confirmed = tidy.ConfirmedChapterOrder.confirm(catalog, draft)
  assert.ok(confirmed)
  draft.operations[0].after = 'last'
  const order = confirmed.resolve(catalog)
  assert.ok(order)
  assert.equal(confirmed.resolve({ ...catalog, workId: 'different' }), undefined)
  assert.equal(confirmed.resolve({ ...catalog, sourceId: 'different' }), undefined)
  assert.equal(confirmed.resolve({ ...catalog, scope: 'partial', chapters: [rows[1]] }), undefined)
  assert.equal(confirmed.resolve({ ...catalog, generation: 'resolved-2' }), undefined)
  assert.equal(confirmed.resolve({ ...catalog, chapters: rows.slice(1) }), undefined)
  assert.equal(tidy.ConfirmedChapterOrder.confirm(catalog, proposal(snapshot, [])), undefined)

  const before = JSON.stringify(rows)
  const baseline = reading.readerChapterNavigation(rows, 'one', catalog.sourceOrder)
  const projected = reading.readerChapterNavigation(rows, 'one', catalog.sourceOrder, undefined, order)
  assert.deepEqual(projected.chapterIds, ['one', 'two', 'three', 'last', 'manual'])
  assert.deepEqual(projected.continuationChapterIds, ['one', 'two', 'three', 'last'])
  assert.deepEqual(reading.readerChapterNavigation(rows, 'manual', catalog.sourceOrder, undefined, order)
    .continuationChapterIds, ['manual'])
  assert.strictEqual(projected.picker[1], rows.find(row => row.id === 'two'))
  assert.equal(reading.firstReaderChapter(rows, catalog.sourceOrder, id => id === 'one', undefined, order).id, 'two')
  assert.equal(reading.firstReaderChapter(rows, catalog.sourceOrder, id => id === 'one').id, 'three')
  const sort = { basis: 'name', locale: 'zh-CN' }
  assert.deepEqual(reading.readerChapterNavigation(rows, 'one', catalog.sourceOrder, sort, order),
    reading.readerChapterNavigation(rows, 'one', catalog.sourceOrder, sort))
  assert.deepEqual(reading.readerChapterNavigation(rows, 'one', catalog.sourceOrder), baseline)
  assert.equal(JSON.stringify(rows), before)
})

test('local scan separates ordering, mixed edition, suspected noise and side-story evidence', () => {
  const titles = ['第3话', '第1话', '單行本 2', '休刊通知', '停更', '公告', '祝賀',
    '賀圖', '紀念頁', '試看', '番外', '外傳', '前傳', '特別篇', '附頁', '加筆']
  const rows = titles.map((title, i) => chapter(String(i), title, 'main', i))
  const snapshot = tidy.createChapterOrderSnapshot(rows)
  const analysis = tidy.detectChapterOrderIssues(snapshot)
  assert.deepEqual(analysis.backwardJumpIds, ['0', '1'])
  assert.deepEqual(analysis.suspectedNoiseIds, ['3', '4', '5', '6', '7', '8', '9'])
  assert.deepEqual(analysis.sideStoryIds, ['10', '11', '12', '13', '14', '15'])
  assert.equal(analysis.suspectedNoiseCount, 7)
  assert.equal(analysis.sideStoryCount, 6)
  assert.ok(analysis.mixedEditionIds.includes('2'))
  assert.deepEqual(analysis.anomalyIds, snapshot.originalIds)
  const overrides = { 2: { edition: 'tankobon' } }
  for (const id of analysis.suspectedNoiseIds) overrides[id] = { skipAutoContinue: true }
  for (const id of analysis.sideStoryIds) overrides[id] = { category: 'extra' }
  const resolved = tidy.detectChapterOrderIssues(snapshot, overrides)
  assert.equal(resolved.mixedEditionCount, 0)
  assert.equal(resolved.suspectedNoiseCount, 0)
  assert.equal(resolved.sideStoryCount, 0)
  assert.deepEqual(resolved.anomalyIds, ['0', '1'])
  const draft = tidy.chapterOrderDraftSnapshot(snapshot, snapshot.originalIds, overrides)
  assert.deepEqual(tidy.detectChapterOrderIssues(draft).anomalyIds, ['0', '1'])
  const signal = tidy.classifyChapterTitle('單行本 2 附頁')
  assert.equal(signal.edition, 'tankobon')
  assert.equal(signal.category, 'volume_extra')
})

test('v2 classifies before moving while retaining wire indices, full IDs and slice context', () => {
  const snapshot = tidy.createChapterOrderSnapshot([
    chapter('a', '第1话', 'main', 0), chapter('b', '第2话', 'main', 1),
    chapter('c', '單行本 3', 'main', 2), chapter('d', '第4话', 'main', 3),
  ])
  const move = { op: 'moveBlock', ids: ['c'], after: 'a' }
  assertRejected(snapshot, proposal(snapshot, [move]), 'crossEditionAnchor')
  const classified = { op: 'classify', ids: ['c'], edition: 'serial', category: 'extra', reason: 'same track' }
  const result = tidy.previewChapterOrderProposal(snapshot, proposal(snapshot, [move, classified]))
  assert.equal(result.accepted, true)
  assert.deepEqual(result.suggestedIds, ['a', 'c', 'b', 'd'])
  assert.equal(result.classifications[0].operationIndex, 1)
  assert.equal(result.classifications[0].reason, 'same track')
  assert.equal(result.suggestedOverrides.c.edition, 'serial')
  assert.equal(result.suggestedOverrides.c.category, 'extra')
  assert.equal(result.moves[0].operationIndex, 0)
  assert.equal(result.moves[0].contextPrev.id, 'a')
  assert.equal(result.moves[0].contextNext.id, 'b')
  assert.equal(result.suggestedItems[1].category, 'extra')
  assert.equal(snapshot.entries[2].edition, undefined)
  const v1 = tidy.previewChapterOrderProposal(snapshot,
    proposal(snapshot, [{ op: 'moveBlock', ids: ['d'], after: 'a' }], { protocolVersion: 1 }))
  assert.equal(v1.accepted, true)
  assertRejected(snapshot, proposal(snapshot, [classified], { protocolVersion: 1 }), 'unsupportedOperation')
})

test('AI classification is atomic and cannot unblock a lock or undo a default skip', () => {
  const original = tidy.createChapterOrderSnapshot([
    chapter('a', '第1话', 'main', 0),
    chapter('locked', '第2话', 'main', 1, { continuationEligible: false }),
    chapter('notice', '休刊公告', 'main', 2),
  ])
  const snapshot = tidy.chapterOrderDraftSnapshot(original, original.originalIds, { notice: { category: 'notice' } })
  const tighten = { op: 'classify', ids: ['a'], skipAutoContinue: true }
  const attempts = [
    [{ op: 'classify', ids: ['locked'], skipAutoContinue: false }, 'continuationWidening'],
    [{ op: 'classify', ids: ['notice'], category: 'main' }, 'continuationWidening'],
    [{ op: 'classify', ids: ['notice'], skipAutoContinue: false }, 'continuationWidening'],
    [{ op: 'classify', ids: ['a'], category: 'extra' }, 'duplicateClassification'],
    [{ op: 'classify', ids: ['missing'], edition: 'other' }, 'unknownId'],
    [{ op: 'classify', ids: ['locked'], edition: null, category: 'extra' }, 'invalidClassification'],
    [{ op: 'moveBlock', ids: ['a'], after: 'a' }, 'cycleDetected'],
  ]
  for (const [operation, code] of attempts) {
    const rejected = assertRejected(snapshot, proposal(snapshot, [tighten, operation]), code)
    assert.deepEqual(rejected.classifications, [])
    assert.deepEqual(Object.keys(rejected.suggestedOverrides), [])
  }
  const extraLock = tidy.chapterOrderDraftSnapshot(original, original.originalIds, { locked: { category: 'extra' } })
  const retag = { op: 'classify', ids: ['locked'], category: 'main' }
  const retagged = tidy.previewChapterOrderProposal(extraLock, proposal(extraLock, [retag]))
  assert.equal(retagged.accepted, true)
  const order = tidy.resolveChapterRanks({ sourceId: 'source', workId: 'work' },
    original, retagged.suggestedIds, retagged.suggestedOverrides)
  assert.equal(order.skipAutoContinue('locked'), undefined)
  assert.deepEqual(reading.continuationChapterIds(original.entries, 'locked', true, undefined, order), ['locked'])
  const manualDraft = tidy.chapterOrderDraftSnapshot(original, original.originalIds,
    { locked: { category: 'notice', skipAutoContinue: false } })
  assertRejected(manualDraft, proposal(manualDraft, [retag]), 'continuationWidening')
  const annotated = tidy.chapterOrderDraftSnapshot(snapshot, snapshot.originalIds, { a: { category: 'notice' } })
  assert.notEqual(annotated.snapshotId, snapshot.snapshotId)
  assertRejected(annotated, proposal(snapshot, [tighten]), 'staleSnapshot')
  const keepSkip = tidy.previewChapterOrderProposal(snapshot,
    proposal(snapshot, [{ op: 'classify', ids: ['notice'], category: 'extra', skipAutoContinue: true }]))
  assert.equal(keepSkip.suggestedOverrides.notice.skipAutoContinue, true)
})

test('workbench draft helpers preserve row identity and report the effective differences by field', () => {
  globalThis.ObservedV2 = value => value
  globalThis.Trace = () => {}
  try {
    const workbench = loadModel('model/ChapterOrderWorkbenchState.ets', {
      './ChapterOrderTidy': tidy, './ReaderChapterSequence': reading, '../i18n/AppStrings': {},
    })
    const snapshot = tidy.createChapterOrderSnapshot([
      chapter('a', '第1话', 'main', 0, { continuationEligible: false }),
      chapter('b', '單行本 1', 'main', 1),
    ])
    const baseline = { orderedIds: ['a', 'b'], overrides: {} }
    const annotated = workbench.applyChapterOrganizationOverrides(snapshot, { b: { category: 'extra', edition: 'tankobon' } },
      ['a', 'missing'], { skipAutoContinue: false })
    const rows = snapshot.entries.map(entry => new workbench.ChapterOrderRow(entry))
    assert.equal(rows[0].sourceManualOnly, true)
    rows.forEach(row => row.setOrganization(annotated[row.entry.id]))
    assert.equal(rows[0].sourceManualOnly, false)
    assert.equal(workbench.filterChapterOrderRows(rows, 'tankobon')[0], rows[1])
    assert.equal(workbench.filterChapterOrderRows(rows, 'other_cat')[0], rows[1])
    assert.equal(workbench.filterChapterOrderRows(rows, 'serial')[0], rows[0])
    assert.deepEqual(workbench.filterChapterOrderRows(rows, 'anomaly', ['b']), [rows[1]])
    const diff = workbench.summarizeChapterOrganizationDraft(snapshot, baseline,
      { orderedIds: ['b', 'a'], overrides: annotated })
    assert.deepEqual(diff, { dirtyCount: 2, reorderedIds: ['b', 'a'], editionChangedIds: ['b'],
      categoryChangedIds: ['b'], skipChangedIds: ['a'] })
    const restored = workbench.applyChapterOrganizationOverrides(snapshot, annotated, ['a', 'b'])
    assert.equal(workbench.summarizeChapterOrganizationDraft(snapshot, baseline,
      { orderedIds: baseline.orderedIds, overrides: restored }).dirtyCount, 0)
  } finally {
    delete globalThis.Trace
    delete globalThis.ObservedV2
  }
})

test('adopting mixed advice updates all four findings and manual edits survive deselection', () => {
  globalThis.ObservedV2 = value => value
  globalThis.Trace = () => {}
  try {
    const workbench = loadModel('model/ChapterOrderWorkbenchState.ets', {
      './ChapterOrderTidy': tidy, './ReaderChapterSequence': reading, '../i18n/AppStrings': {},
    })
    const snapshot = tidy.createChapterOrderSnapshot([
      chapter('one', '01話', 'main', 0),
      chapter('four', '04話', 'main', 1),
      chapter('notice', '下週休刊通知', 'main', 2),
      chapter('two', '02話', 'main', 3),
      chapter('three', '03話', 'main', 4),
      chapter('volume', '單行本 第1卷', 'main', 5),
      chapter('extra', '番外篇', 'main', 6),
    ])
    const initial = { orderedIds: snapshot.originalIds, overrides: {} }
    assert.deepEqual(workbench.chapterOrderMetricFindings(snapshot, initial),
      { jump: ['two'], edition: ['volume'], noise: ['notice'], category: ['extra'] })

    const operations = [
      { op: 'moveBlock', ids: ['four'], after: 'three' },
      { op: 'classify', ids: ['notice'], category: 'notice', skipAutoContinue: true },
      { op: 'classify', ids: ['volume'], edition: 'tankobon' },
      { op: 'classify', ids: ['extra'], category: 'extra' },
    ]
    const accepted = tidy.previewChapterOrderProposal(snapshot, proposal(snapshot, operations))
    assert.equal(accepted.accepted, true, accepted.errors[0]?.code)
    const full = { orderedIds: accepted.suggestedIds, overrides: accepted.suggestedOverrides }
    assert.deepEqual(workbench.chapterOrderMetricFindings(snapshot, full),
      { jump: [], edition: [], noise: [], category: [] })
    assert.equal(accepted.moves[0].contextPrev.id, 'three')
    assert.equal(accepted.moves[0].contextNext.id, 'volume')
    assert.deepEqual(accepted.moves[0].shifted.map(item => item.id), ['notice', 'two', 'three'])

    const partial = tidy.previewChapterOrderProposal(snapshot, proposal(snapshot, [operations[0], operations[2]]))
    const manual = new Map([['notice', { category: 'celebration', skipAutoContinue: true }]])
    const effective = workbench.mergeChapterDraftOverrides(initial.overrides, partial.suggestedOverrides, manual)
    const reanalyzed = workbench.mergeChapterDraftOverrides(effective, accepted.suggestedOverrides, manual)
    assert.equal(accepted.suggestedOverrides.notice.category, 'notice')
    assert.equal(reanalyzed.notice.category, 'celebration')
    assert.deepEqual(workbench.chapterOrderMetricFindings(snapshot,
      { orderedIds: partial.suggestedIds, overrides: effective }),
    { jump: [], edition: [], noise: [], category: ['extra'] })
    assert.equal(effective.notice.category, 'celebration')
    assert.deepEqual(initial.overrides, {})
  } finally {
    delete globalThis.Trace
    delete globalThis.ObservedV2
  }
})

test('the first reader chapter skips a source-eligible notice when falling back to number, date or explicit sort', () => {
  const order = { sourceId: 'source', workId: 'work', rank: () => undefined,
    skipAutoContinue: id => id === 'notice' ? true : undefined }
  const numbered = [
    { id: 'notice', title: '休刊通知', continuationEligible: true, chapterNumber: 0 },
    { id: 'chapter', title: '第1话', continuationEligible: true, chapterNumber: 1 },
  ]
  const dated = numbered.map((row, index) => ({ ...row, chapterNumber: undefined, dateUpload: 1000 + index }))
  assert.equal(reading.firstReaderChapter(numbered, undefined, undefined, undefined, order).id, 'chapter')
  assert.equal(reading.firstReaderChapter(dated, undefined, undefined, undefined, order).id, 'chapter')
  assert.equal(reading.firstReaderChapter(numbered, undefined, undefined, { basis: 'chapter_number' }, order).id, 'chapter')
  assert.equal(reading.firstReaderChapter(dated, undefined, undefined, { basis: 'upload_date' }, order).id, 'chapter')
  assert.equal(reading.firstReaderChapter(numbered.slice(0, 1), undefined, undefined, undefined, order), undefined)
})

test('notice evidence distinguishes publication headings from story titles', () => {
  const cases = [
    // Real Baozi catalog rows captured on the 201 device.
    ['公告', 'notice'],
    ['頂上戰爭的公告', 'notice'],
    ['第一章/房間', 'main'],
    // Boundary examples independent of the device catalog.
    ['【下週休刊通知】', 'notice'],
    ['連載變更公告', 'notice'],
    ['慶賀週年番外', 'extra'],
    ['十週年賀圖', 'celebration'],
    ['第八十一章／頂上戰爭的公告', 'main'],
    ['第22話：停更？', 'main'],
    ['公告欄的祕密', 'main'],
    ['雜項', 'main'],
  ]
  const rows = cases.map(([title], i) => chapter(String(i), title, 'main', i))
  const snapshot = tidy.createChapterOrderSnapshot(rows)
  for (const [title, category] of cases) assert.equal(tidy.classifyChapterTitle(title).category, category, title)
  assert.deepEqual(tidy.detectChapterOrderIssues(snapshot).suspectedNoiseIds, ['0', '1', '3', '4', '6'])
  // Local evidence must not change continuation before the user applies a draft.
  for (const entry of snapshot.entries) assert.equal(tidy.chapterOrganization(entry).skipAutoContinue, false)
})

function workbenchRuntime(extra = []) {
  const appStrings = { get: key => key, format: (key, ...args) => [key, ...args].join(':') }
  const previousObserved = global.ObservedV2
  const previousTrace = global.Trace
  global.ObservedV2 = target => target
  global.Trace = () => {}
  let workbench
  try {
    workbench = loadModel('model/ChapterOrderWorkbenchState.ets', {
      '../i18n/AppStrings': { AppStrings: appStrings },
      './ChapterOrderTidy': tidy,
      './ReaderChapterSequence': reading,
    })
  } finally {
    global.ObservedV2 = previousObserved
    global.Trace = previousTrace
  }

  // ArkUI declarative builders require a device. Compile the real controller
  // methods and replace only the network, persistence, and UI receipt bindings.
  const source = fs.readFileSync(path.join(base, 'pages/ChapterOrderWorkbench.ets'), 'utf8')
  const controllerSource = source.slice(0, source.indexOf('\n  @Builder')).replace('struct ChapterOrderWorkbench', 'class ChapterOrderWorkbench')
  const ast = ts.createSourceFile('workbench.ts', controllerSource, ts.ScriptTarget.ES2020, true)
  const controller = ast.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'ChapterOrderWorkbench')
  const methods = new Set([...extra, 'canEdit', 'canAnalyze', 'analyze', 'saveChapter', 'move', 'undoDraft', 'catalogCurrent',
    'invalidateAnalysis', 'cancelAnalysis', 'checkRetry', 'confirmSegments', 'retireSuggestions', 'errorText', 'rebuild', 'updateCards'])
  const sourceMethods = controller.members.filter(member => methods.has(member.name?.getText(ast)))
    .map(member => member.getText(ast).replace(/^@(?:Computed|Monitor\([^)]*\))\s+/, '')).join('\n')
  const js = ts.transpileModule('class Workbench {\n' + sourceMethods + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2020 },
  }).outputText
  return { js, workbench, appStrings }
}

test('workbench keeps one delayed analysis across tabs and preserves manual edits and route identity', async () => {
  const { js, workbench, appStrings } = workbenchRuntime(['refreshBinding', 'publishGlmFailure', 'offerGlmSwitch', 'switchGlm'])
  const requests = []
  const prompts = []
  let switches = 0
  let binding = { sourceProfileId: 'bound-source', modelId: 'bound-model', reasoningEffort: 'low' }
  let bindingRevision = 0
  let profile = { sourceProfileId: 'bound-source', sourceRevision: 1, requestIdentity: () => 'bound-source@1' }
  const deps = {
    ...tidy, ...workbench, AppStrings: appStrings, t: appStrings.get,
    chapterOrderDoubtText: value => value ?? '',
    ChapterOrderSettings: {
      get revision() { return bindingRevision },
      resolveEffectiveBinding: () => binding, bindingProblem: () => '', routeHint: () => undefined,
      isCurrent: (_context, selected, revision) => selected === binding && revision === bindingRevision,
    },
    canOfferGlmSwitch: error => error.codes?.[0] === 'http_429_glm_1113',
    chapterOrderHttpErrorText: code => code, komaAlertOptions: options => options,
    KomaTranslationSettings: {
      load: async () => ({ llmSources: [{ profile }] }),
      glmSwitchCurrent: (registry, expected) => registry.llmSources[0].profile.sourceRevision === expected.sourceRevision,
      switchGlmGeneral: async (expected, model, current) => {
        assert.equal(expected, profile)
        assert.equal(model, binding.modelId)
        assert.ok(current())
        switches++
        return true
      },
    },
    DiagnosticLogger: { info() {}, error() {} },
    requestChapterOrderSuggestion: (_context, snapshot, _profile, model, _hint, options) =>
      new Promise((resolve, reject) => requests.push({ snapshot, model, options, resolve, reject })),
  }
  const Workbench = new Function(...Object.keys(deps), js + '\nreturn Workbench')(...Object.values(deps))
  const rows = ['第1话', '第2话', '第3话', '公告', '第4话'].map((title, i) => chapter(String(i + 1), title, 'main', i))
  const catalog = { sourceId: 'source', workId: 'work', scope: 'complete', chapters: rows }
  const snapshot = tidy.createChapterOrderSnapshot(rows, catalog)
  const saved = { orderedIds: snapshot.originalIds, overrides: {} }
  const rowSlots = new Map(snapshot.entries.map(entry => [entry.id, new workbench.ChapterOrderRow(entry)]))
  const ui = new Workbench()
  const tabs = { selected: 0, counts: [0, 0] }
  let current = catalog
  Object.assign(ui, {
    route: { busy: false, catalog, currentCatalog: () => current, chrome: { tabs } },
    saved, draft: saved, editBase: saved, snapshot, rowSlots,
    catalogEditable: true, modelProblem: '', loadingBinding: false, lifetime: 1, undoRevision: 0, bindingRead: 0,
    moves: [], manuallyMoved: new Set(), manual: new Map(), chosen: [], cards: [], proposalRevision: 0,
    editing: { id: '4' },
    context: () => ({}),
    toast: () => {},
    projectDraft(draft) {
      this.draft = draft
      this.rows = workbench.positionChapterOrderRows(draft.orderedIds, rowSlots)
    },
  })
  ui.projectDraft(saved)
  const pending = ui.analyze()
  await Promise.resolve()
  tabs.selected = 1
  assert.equal(ui.route.busy, true)
  assert.equal(ui.canEdit, true)
  assert.equal(ui.saveChapter({ category: 'celebration', skipAutoContinue: true }), '')
  assert.equal(ui.move('2', 2), true)
  tabs.selected = 0
  await ui.analyze()
  assert.equal(requests.length, 1)
  const first = requests[0]
  assert.equal(first.model, binding.modelId)
  assert.equal(first.options.reasoningEffort, 'low')
  assert.equal(first.options.bindingCurrent(), true)
  assert.deepEqual(first.snapshot.originalIds, saved.orderedIds)
  first.resolve(proposal(first.snapshot, [
    { op: 'classify', ids: ['4'], category: 'notice' },
    { op: 'moveBlock', ids: ['5'], after: '1' },
  ]))
  await pending
  assert.equal(ui.route.busy, false)
  assert.equal(ui.draft.overrides['4'].category, 'celebration')
  assert.deepEqual(ui.draft.orderedIds, ['1', '3', '2', '4', '5'])
  assert.equal(ui.cards.length, 2)
  assert.equal(ui.cards[1].selected, false)

  const failing = ui.analyze()
  await Promise.resolve()
  requests[1].reject({ codes: ['transport'] })
  await failing
  assert.equal(ui.analysisError, 'chapter_order_network_error')
  assert.equal(ui.route.busy, false)
  assert.equal(ui.draft.overrides['4'].category, 'celebration')
  const retry = ui.analyze()
  await Promise.resolve()
  requests[2].resolve(proposal(requests[2].snapshot, [], { reason: 'no changes' }))
  await retry
  assert.equal(ui.noSuggestion, 'no changes')
  assert.equal(ui.draft.overrides['4'].category, 'celebration')
  assert.deepEqual(ui.draft.orderedIds, ['1', '3', '2', '4', '5'])

  const reanalyzing = ui.analyze()
  await Promise.resolve()
  requests[3].resolve(proposal(requests[3].snapshot, [{ op: 'moveBlock', ids: ['2'], after: '5' }]))
  await reanalyzing
  assert.deepEqual(ui.draft.orderedIds, ['1', '3', '2', '4', '5'])
  assert.equal(ui.cards[0].selected, false)

  const changed = ui.analyze()
  await Promise.resolve()
  binding = { ...binding, reasoningEffort: 'high' }
  bindingRevision++
  assert.equal(requests[4].options.bindingCurrent(), false)
  requests[4].resolve(proposal(requests[4].snapshot, [], { reason: 'from the old depth' }))
  await changed
  assert.equal(ui.analysisError, 'chapter_order_binding_changed')
  assert.equal(ui.noSuggestion, '')
  assert.deepEqual(ui.draft.orderedIds, ['1', '3', '2', '4', '5'])

  const leaving = ui.analyze()
  await Promise.resolve()
  assert.equal(requests[5].options.reasoningEffort, 'high')
  ui.invalidateAnalysis()
  requests[5].resolve(proposal(requests[5].snapshot, [], { reason: 'late' }))
  await leaving
  assert.equal(ui.noSuggestion, '')
  assert.equal(ui.route.busy, false)
  const stale = ui.analyze()
  await Promise.resolve()
  current = { ...catalog, chapters: rows.slice(1) }
  requests[6].resolve(proposal(requests[6].snapshot, [], { reason: 'wrong catalog' }))
  await stale
  assert.equal(ui.noSuggestion, '')
  assert.equal(ui.catalogProblem, 'chapter_order_stale')
  assert.equal(ui.draft.overrides['4'].category, 'celebration')

  current = catalog
  ui.catalogEditable = true
  ui.route.visible = true
  ui.getUIContext = () => ({ showAlertDialog: options => prompts.push(options) })
  const draft = ui.draft
  const deny = async () => {
    const before = requests.length
    const pending = ui.analyze()
    await Promise.resolve()
    requests[before].reject({ codes: ['http_429_glm_1113'] })
    await pending
    assert.equal(requests.length, before + 1)
    return prompts.pop()
  }
  const messages = []
  ui.toast = message => messages.push(message)
  const shown = async () => {
    ui.route.visible = true
    const sent = requests.length
    await Promise.all([ui.refreshBinding(), ui.refreshBinding()])
    assert.equal(requests.length, sent)
  }
  const covered = async () => {
    const pending = deny()
    ui.route.visible = false
    assert.equal(await pending, undefined)
    assert.equal(ui.analysisError, '')
  }

  // A new Key was saved while Settings covered the route, before the old reply arrived.
  const oldKey = ui.analyze()
  await Promise.resolve()
  ui.route.visible = false
  profile = { ...profile, sourceRevision: 2 }
  await shown()
  requests.at(-1).reject({ codes: ['http_429_glm_1113'] })
  await oldKey
  assert.equal(ui.analysisError, 'chapter_order_binding_changed')
  assert.deepEqual(messages, ['chapter_order_binding_changed'])
  assert.equal(prompts.length, 0)

  await covered()
  const load = deps.KomaTranslationSettings.load
  deps.KomaTranslationSettings.load = async () => { throw Error('read failed') }
  await shown()
  assert.equal(ui.analysisError, 'chapter_order_settings_load_failed')
  assert.equal(ui.modelProblem, '')
  assert.equal(ui.canAnalyze, true)
  assert.equal(prompts.length, 0)
  deps.KomaTranslationSettings.load = load
  await shown()
  await shown()
  assert.equal(prompts.length, 1)
  const returned = prompts.pop()
  returned.cancel()
  await shown()
  assert.equal(prompts.length, 0)
  returned.secondaryButton.action()
  assert.equal(switches, 0)
  profile = { ...profile, sourceRevision: profile.sourceRevision + 1 }
  await shown()
  assert.equal(ui.analysisError, '', 'dismissed billing error must not follow a new Key')

  await covered()
  profile = { ...profile, sourceRevision: profile.sourceRevision + 1 }
  await shown()
  assert.equal(ui.analysisError, 'chapter_order_binding_changed')
  await covered()
  bindingRevision++
  await shown()
  assert.equal(ui.analysisError, 'chapter_order_binding_changed')
  await covered()
  current = { ...catalog, chapters: rows.slice(1) }
  await shown()
  assert.equal(ui.catalogEditable, false)
  current = catalog
  ui.catalogEditable = true
  await covered()
  ui.invalidateAnalysis()
  await shown()
  assert.equal(prompts.length, 0)
  assert.equal(ui.analysisError, '')

  const canceled = await deny()
  canceled.primaryButton.action()
  await shown()
  assert.equal(ui.analysisError, 'http_429_glm_1113')
  ui.route.visible = false
  binding = { ...binding, modelId: 'another-model' }
  bindingRevision++
  await shown()
  assert.ok(ui.modelLabel.endsWith(binding.modelId))
  assert.equal(ui.analysisError, '', 'a dismissed denial still belongs to the original model')
  assert.equal(prompts.length, 0)
  assert.equal(switches, 0)
  const late = await deny()
  bindingRevision++
  late.secondaryButton.action()
  assert.equal(switches, 0)
  const replaced = await deny()
  await covered()
  await shown()
  replaced.secondaryButton.action()
  assert.equal(switches, 0)
  const confirmed = prompts.pop()
  const count = requests.length
  confirmed.secondaryButton.action()
  await Promise.resolve()
  assert.equal(switches, 1)
  await shown()
  assert.equal(prompts.length, 0)
  assert.equal(requests.length, count)
  assert.equal(ui.analysisError, '')
  assert.equal(ui.draft, draft)
  await deny() // Only another deliberate tap can send a new request.
  assert.equal(requests.length, count + 1)

  // Reuse the real controller and native dialog callbacks after a structured
  // denial. A dismissed plan cannot turn into consent or invalidate a new run.
  const start = async () => {
    const pending = ui.analyze()
    await Promise.resolve()
    return { pending, request: requests.at(-1) }
  }
  const rejected = await start()
  rejected.request.reject({ codes: ['http_400_context'], retryBytes: 25000 })
  await rejected.pending
  const declined = await start()
  assert.equal(declined.request.options.retryBytes, 25000)
  const confirmation = declined.request.options.confirmSegments(3)
  const dialog = prompts.pop()
  assert.ok(dialog.message.endsWith(':3:3'))
  dialog.primaryButton.action()
  dialog.secondaryButton.action()
  assert.equal(await confirmation, false)
  declined.request.reject({ codes: ['cancelled'] })
  await declined.pending
  const approved = await start()
  assert.equal(approved.request.options.retryBytes, 25000)
  const consent = approved.request.options.confirmSegments(3)
  prompts.pop().secondaryButton.action()
  assert.equal(await consent, true)
  approved.request.options.onProgress(2, 3)
  assert.equal(ui.segmentProgress, 'chapter_order_split_progress:2:3')
  let aborted = false
  approved.request.options.registerCancel(() => { aborted = true })
  ui.saveChapter({ category: 'prequel' })
  assert.equal(aborted, true)
  assert.equal(approved.request.options.bindingCurrent(), false)
  assert.equal(ui.retryPlan, undefined)
  const newer = await start()
  approved.request.resolve(proposal(snapshot, [], { reason: 'stale' }))
  await approved.pending
  assert.equal(ui.route.busy, true)
  newer.request.resolve(proposal(snapshot, [], { doubt: 'uncertain' }))
  await newer.pending
  assert.equal(ui.analysisDoubt, 'uncertain')
  assert.equal(ui.noSuggestion, '')
  assert.equal(ui.draft.overrides['4'].category, 'prequel')
})

test('manual draft, empty undo and native drag publish coherent rows on their own clocks', () => {
  const { js, workbench } = workbenchRuntime(['projectDraft', 'refreshManualList', 'paintRow', 'publishRows',
    'filterRows', 'filteredRows', 'interactiveIds', 'setFilter', 'manualOffset', 'canDrag', 'drag', 'batchToolbar',
    'batchAction', 'toolbarActions', 'applyBatch', 'selectChapter', 'toggleBatch'])
  const frames = []
  const timings = []
  const layout = () => ({ layoutMotion: 'on' })
  const deps = { ...tidy, ...workbench, Edge: {}, t: key => key, $r: key => key, connectLibraryCoverLayout: layout,
    removeRetainedKeys: () => {}, Curve: {}, appMotion: () => ({ duration: ms => ms }),
    beginAppMotion: () => () => {}, LibraryGridFrame: class { constructor(fn) { this.onFrame = fn } } }
  const motion = fs.readFileSync(path.join(base, 'state/LibraryMotion.ets'), 'utf8')
    .replace(/^import .*$/gm, '').replace(/@(?:ObservedV2|Trace)\s+/g, '')
  const library = {}
  new Function('exports', ...Object.keys(deps), ts.transpileModule(motion, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText)(library, ...Object.values(deps))
  const Workbench = new Function(...Object.keys(deps), js + '\nreturn Workbench')(...Object.values(deps))
  const ui = new Workbench()
  const catalog = { sourceId: 's', workId: 'w', scope: 'complete',
    chapters: [chapter('A', '番外', 'main', 0), chapter('B', '第1话', 'main', 1)] }
  const snapshot = tidy.createChapterOrderSnapshot(catalog.chapters, catalog)
  const saved = { orderedIds: ['A', 'B'], overrides: { A: { category: 'extra' } } }
  const native = new workbench.ChapterOrderRowSource()
  const drain = () => { while (frames.length) frames.shift().onFrame() }
  const painted = () => ui.paintedRows.map(row => [row.entry.id, row.position, row.category])
  let reloads = 0
  native.registerDataChangeListener({ onDataReloaded() { reloads++ } })
  Object.assign(ui, {
    route: { catalog, currentCatalog: () => catalog, chrome: { availableScroller: { scrollEdge() {} }, tabs: { selected: 1 }, search: { query: '' } } },
    getUIContext: () => ({ postFrameCallback: frame => frames.push(frame),
      animateTo(options, publish) { timings.push(options.duration); publish(); options.onFinish() } }),
    manualMotion: { reset() {}, cancelReorder() {}, reorder(_ui, _view, _first, publish) { frames.push({ onFrame: publish }) } },
    manualSource: native, checks: new library.SelectionControls(), emptyMotion: new library.LibraryContentMotion(),
    snapshot, saved, editBase: saved, editing: { id: 'A' }, catalogEditable: true, toast() {},
    rowSlots: new Map(snapshot.entries.map(entry => [entry.id, new workbench.ChapterOrderRow(entry)])),
    paintedSlots: new Map(), paintedRows: [], nativeMoveRevision: 0, manual: new Map(), moves: [], manuallyMoved: new Set(),
    chosen: [], selected: [], filter: 'all', batch: false, undoRevision: 0,
  })
  ui.projectDraft(saved)
  const original = [['A', 0, 'extra'], ['B', 1, 'main']]
  assert.deepEqual(painted(), original)
  assert.equal(ui.saveChapter({ category: 'notice' }, 1), '')
  assert.deepEqual(ui.draft.orderedIds, ['B', 'A'])
  assert.equal(ui.rows[1].category, 'notice')
  assert.deepEqual(painted(), original)
  drain()
  assert.deepEqual(painted(), [['B', 0, 'main'], ['A', 1, 'notice']])
  ui.toolbarActions[0].onClick()
  drain()
  assert.deepEqual(painted(), original)
  ui.setFilter('other_cat')
  drain()
  ui.toggleBatch()
  ui.selectChapter('A')
  ui.toolbarActions.find(action => action.id === 'chapter_organize_batch_main').onClick()
  assert.equal(ui.interactiveIds.size, 0)
  assert.deepEqual(painted(), [original[0]])
  drain()
  assert.deepEqual(painted(), [])
  timings.length = 0
  ui.toolbarActions[0].onClick()
  assert.deepEqual(painted(), [])
  drain()
  assert.deepEqual(painted(), [original[0]])
  assert.ok(timings.some(ms => ms > 0))
  ui.setFilter('all')
  drain()
  reloads = 0
  ui.drag(0, 1)
  assert.deepEqual(ui.draft.orderedIds, ['B', 'A'])
  assert.equal(native.getData(0).entry.id, 'B')
  assert.equal(reloads, 0)
  assert.equal(frames.length, 0)

  // Run the floating toolbar's real publication against the same frame queue.
  const toolbar = fs.readFileSync(path.join(base, 'components/ui/KomaSelectionToolbar.ets'), 'utf8')
    .replace('struct KomaSelectionToolbar', 'class KomaSelectionToolbar')
  const tree = ts.createSourceFile('toolbar.ts', toolbar, ts.ScriptTarget.ES2020, true)
  const controls = tree.statements.find(n => ts.isClassDeclaration(n) && n.name.text === 'KomaSelectionToolbar')
  const body = controls.members.filter(n => ['aboutToAppear', 'publishCount', 'updateCount'].includes(n.name?.getText(tree)))
    .map(n => n.getText(tree).replace(/^@Monitor\([^)]*\)\s+/, '')).join('\n')
  const Bar = new Function(ts.transpileModule('class Bar {' + body + '} return Bar', {
    compilerOptions: { target: ts.ScriptTarget.ES2020 },
  }).outputText)()
  const bar = Object.assign(new Bar(), { countValue: '2', countCaption: '已选', getUIContext: ui.getUIContext,
    countMotion: new library.LibraryContentMotion() })
  bar.aboutToAppear()
  bar.countValue = '3'
  bar.countCaption = '变更'
  bar.updateCount()
  assert.deepEqual([bar.drawnCount, bar.drawnCaption], ['2', '已选'])
  drain()
  assert.deepEqual([bar.drawnCount, bar.drawnCaption], ['3', '变更'])
})
