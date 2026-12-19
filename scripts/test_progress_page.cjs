const test = require('node:test')
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { join } = require('node:path')
const vm = require('node:vm')

// Exercise the same inline scripts as the standalone page, with polling disabled.
const page = vm.createContext({
  document: { querySelector: () => ({ addEventListener() {} }) },
  fetch: () => new Promise(() => {}), setInterval() {}, AbortSignal,
})
const html = readFileSync(join(__dirname, '../docs/qa/koma-production-progress.html'), 'utf8')
for (const script of html.split('<script>').slice(1)) {
  vm.runInContext(script.split('</script>')[0], page)
}

test('waiting and parked items still have one stage, with independently selectable conditions', () => {
  const waiting = { kind: 'external', progressPhase: 'verification' }
  const parked = { kind: 'parked', progressPhase: 'needs_work' }
  const items = [waiting, parked, { kind: 'open' }, { kind: 'accepted' }]
  const count = (stage, filter) => items.filter(item => page.matchesFilter(item, stage, filter)).length
  assert.equal(count('needs_work'), 2)
  assert.equal(count('needs_work', 'not_parked'), 1)
  assert.equal(count('verification'), 1)
  assert.equal(count('verification', 'external'), 1)
  assert.equal(count('accepted'), 1)
  assert.equal(page.queueGroup({ kind: 'external' }), 'unclassified')
})

test('bookkeeping leaves activity alone and reopening keeps the original report time', () => {
  const reportedAt = '2026-12-01T10:00:00+08:00'
  const reopenedAt = '2026-12-04T10:00:00+08:00'
  const items = [{ id: 'a', reportedAt, reopenedAt }, { id: 'b' }]
  const timeline = [
    { itemIds: ['a', 'b'], at: '2026-12-03T09:00:00+08:00' },
    { itemId: 'a', at: '2026-12-05T09:00:00+08:00', affectsActivity: false },
  ]
  const times = page.issueTimes({ items, timeline })
  assert.equal(times.get('a').submitted, Date.parse(reportedAt))
  assert.equal(times.get('a').activity, Date.parse(reopenedAt))
  assert.equal(times.get('b').submitted, Date.parse(timeline[0].at))
  assert.equal(times.get('b').activity, Date.parse(timeline[0].at))
})
