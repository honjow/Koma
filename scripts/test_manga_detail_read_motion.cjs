const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const ts = require(process.env.KOMA_TYPESCRIPT ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

const file = path.join(__dirname, '../entry/src/main/ets/components/MangaDetailReadButton.ets')
const source = fs.readFileSync(file, 'utf8').replace(/\bstruct /g, 'class ')
const tree = ts.createSourceFile(file, source, ts.ScriptTarget.Latest, true)
const motion = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'MangaDetailReadMotion')
const component = tree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'MangaDetailReadButton')
const frame = component.members.find(node => ts.isGetAccessorDeclaration(node) && node.name.getText(tree) === 'frame')
const pixelFrame = component.members.find(node =>
  ts.isGetAccessorDeclaration(node) && node.name.getText(tree) === 'pixelFrame')
const declarations = tree.statements.slice(0, tree.statements.indexOf(motion) + 1)
  .filter(node => !ts.isImportDeclaration(node)).map(node => node.getText(tree)).join('\n')
const js = ts.transpileModule(`${declarations}
export class Geometry { ${frame.getText(tree)} ${pixelFrame.getText(tree)} }
export { readLabelMask, readButtonPx }
`, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020,
  experimentalDecorators: true } }).outputText
const ScrollSource = { EDGE_EFFECT: 0, DRAG: 1, OTHER_USER_INPUT: 2, SCROLL_BAR: 3, FLING: 4, SCROLL_BAR_FLING: 5 }

function fixture(end, density = 1) {
  const output = {}
  let now = 0
  vm.runInNewContext(js, { exports: output, ScrollSource, ThemeConstants: { SPACE_SM: 8 },
    ObservedV2: value => value, Trace: () => {}, Computed: () => {},
    systemDateTime: { TimeType: { ACTIVE: 0 }, getUptime: () => now },
  })
  const motion = new output.MangaDetailReadMotion()
  motion.pose = { openness: 1 - end, strain: 0 }
  const geometry = new output.Geometry()
  Object.assign(geometry, {
    motionState: motion, preferredExpandedWidth: 326, viewportWidth: 420, leftInset: 12, rightInset: 12,
  })
  const animations = []
  const ui = { vp2px: value => value * density, px2vp: value => value / density, createAnimator(options) {
    const animator = { options, play() {}, cancel() { this.cancelled = true } }
    animations.push(animator)
    return animator
  } }
  function scroll(speed, time, target = end, offset = 500, source = ScrollSource.DRAG) {
    now += time
    motion.willScroll(source)
    motion.followScroll((target === 0 ? 1 : -1) * speed * time / 1000, offset, ui)
  }
  geometry.getUIContext = () => ui
  return { motion, geometry, ui, animations, scroll, readLabelMask: output.readLabelMask,
    readButtonPx: output.readButtonPx, wait: time => { now += time } }
}

function arrival(end, speed, density) {
  const f = fixture(end, density)
  f.motion.beginScroll()
  for (let i = 0; !f.animations.length && i < 150; i++) {
    f.scroll(speed, 16, end, 500, i > 1 && speed > 500 ? ScrollSource.FLING : ScrollSource.DRAG)
  }
  const animator = f.animations.at(-1)
  assert.ok(animator, 'scroll should have crossed the ordinary settle threshold')
  return { ...f, animator }
}

function sample(f, time) {
  f.animator.onFrame(time)
  const { openness, strain } = f.motion.pose
  const { availableWidth, width, iconX, contentX } = f.geometry.frame
  const left = f.geometry.leftInset + (availableWidth - width) * f.motion.edge
  return { openness, strain, left, width, icon: left + iconX, content: left + contentX }
}

test('both render paths keep the play slot on the same screen pixel as the capsule changes width', () => {
  for (const density of [2.75, 3, 3.25, 3.5]) {
    for (const viewport of [1319, 1320]) {
      const f = fixture(0, density)
      Object.assign(f.geometry, { viewportWidth: viewport / density, leftInset: 13.2, rightInset: 8.4 })
      const left = Math.round(13.2 * density)
      const right = Math.round(viewport - 8.4 * density)
      const slot = Math.round(54 * density)
      const widths = new Set()
      for (const edge of [0, 1]) {
        f.motion.edge = edge
        const icon = edge === 0 ? left : right - slot
        for (let step = 0; step <= 1000; step++) {
          f.motion.pose = { openness: step / 1000, strain: 0 }
          const pixels = f.geometry.pixelFrame
          widths.add(pixels.width)
          assert.ok(pixels.tabsWidth === viewport || pixels.tabsWidth === viewport + 1)
          assert.equal(pixels.tabsWidth - pixels.width, 2 * pixels.tabsInset)
          // Explicit px lengths retain their exact value through ArkUI's floor.
          const layout = value => Math.floor(Number.parseFloat(f.readButtonPx(value)))
          const nativeInset = (layout(pixels.tabsWidth) - layout(pixels.width)) / 2
          assert.ok(Number.isInteger(nativeInset))
          assert.equal(layout(pixels.tabsLeft) + nativeInset + layout(pixels.iconX), icon, 'floating Tabs')
          assert.equal(layout(pixels.left) + layout(pixels.iconX), icon, 'fallback stack')
          assert.equal(layout(pixels.contentX), Math.round((edge === 0 ? 54 : 22) * density))
        }
        assert.equal(f.geometry.frame.contentMask, undefined)
        assert.equal(f.geometry.frame.contentOpacity, 1)
      }
      assert.ok([...widths].some(width => widths.has(width + 1)), 'the capsule retains 1 px resolution')
    }
  }
})

test('pixel alignment preserves a one-way hand change and the single recoil peak', () => {
  for (const density of [2.75, 3, 3.25, 3.5]) {
    for (const end of [0, 1]) {
      for (const speed of [60, 250, 1200]) {
        const f = arrival(end, speed, density)
        const iconAt = () => {
          const frame = f.geometry.pixelFrame
          return frame.left + frame.iconX
        }
        for (const edge of [0, 1]) {
          f.motion.edge = edge
          sample(f, 1)
          const rest = iconAt()
          const excursion = []
          for (let i = 0; i <= 1000; i++) {
            const pose = sample(f, i / 1000)
            const distance = (iconAt() - rest) * (end === edge ? -1 : 1)
            assert.ok(distance >= 0)
            if (pose.strain === 0) assert.equal(iconAt(), rest)
            excursion.push(Math.abs(distance))
          }
          const peak = Math.max(...excursion)
          const turn = excursion.indexOf(peak)
          assert.ok(speed === 60 || peak >= 1)
          assert.ok(excursion.every((px, i) => i === 0 ||
            (i <= turn ? px >= excursion[i - 1] : px <= excursion[i - 1])))
          assert.equal(excursion.at(-1), 0)
        }
        sample(f, 0.55)
        let previous = -Infinity
        for (let i = 0; i <= 1000; i++) {
          f.motion.edge = i / 1000
          const icon = iconAt()
          assert.ok(icon >= previous && Number.isInteger(f.geometry.pixelFrame.iconX))
          previous = icon
        }
      }
    }
  }
})

test('both directions keep the original follow phase and release destination', () => {
  for (const end of [0, 1]) {
    const f = fixture(end)
    f.motion.beginScroll()
    const scrollDistance = 39
    for (let i = 0; i < 13; i++) f.scroll(187.5, 16)
    const expectedTravel = 0.68 * (scrollDistance - 8) / 58
    assert.ok(Math.abs(f.motion.pose.openness - (end === 1 ? expectedTravel : 1 - expectedTravel)) < 1e-12)
    assert.equal(f.motion.pose.strain, 0)
    assert.equal(f.animations.length, 0)
    f.motion.settle(f.ui)
    f.animations[0].onFinish()
    assert.equal(f.motion.pose.openness, end)
  }
})

test('slow, medium and fast arrivals give progressively larger single peaks within the old limits', () => {
  for (const end of [0, 1]) {
    const peaks = []
    for (const speed of [60, 250, 1200]) {
      const f = arrival(end, speed)
      const frames = Array.from({ length: 1001 }, (_, frame) => sample(f, frame / 1000))
      const recoil = frames.map(pose => pose.strain * (end === 0 ? -1 : 1))
      const maximum = Math.max(...recoil)
      const peak = recoil.indexOf(maximum)
      assert.ok(recoil.every((value, i) => i === 0 ||
        (i <= peak ? value + 1e-10 >= recoil[i - 1] : value <= recoil[i - 1] + 1e-10)))
      assert.ok(frames.every(frame => frame.width >= 48 && frame.width <= 338))
      assert.ok(Math.abs(frames.at(-1).strain) < 1e-12)
      assert.equal(frames.at(-1).openness, end)
      peaks.push(maximum)
    }
    const limit = end === 0 ? 0.05 : 0.024
    assert.ok(peaks[0] < limit * 0.05)
    assert.ok(peaks[1] > limit * 0.3 && peaks[1] < limit * 0.6)
    assert.ok(peaks[2] > limit * 0.9 && peaks[2] <= limit)
  }
})

test('tip, icon and content carry finite continuous velocity through the landing and rebound', () => {
  for (const end of [0, 1]) {
    for (const speed of [60, 250, 1200]) {
      const f = arrival(end, speed)
      for (const edge of [0, 0.25, 1]) {
        f.motion.edge = edge
        const fields = ['left', 'width', 'icon', 'content']
        // Compare neighboring secants throughout the approach and recoil.
        // This catches a clipped width or a transfer that only matches position.
        for (let i = 241; i < 1000; i++) {
          const t = i / 1000
          const a = sample(f, t - 0.001)
          const b = sample(f, t)
          const c = sample(f, t + 0.001)
          for (const key of fields) {
            assert.ok(Math.abs(c[key] - 2 * b[key] + a[key]) < 0.15, `${key} jumps at ${t}`)
          }
        }
        // Find the geometric boundary in the real frame output and compare
        // one-sided velocities close enough to distinguish a kink from curvature.
        const nominal = end === 0 ? 54 : 326
        let low = 0.25
        let high = 0.5
        for (let i = 0; i < 45; i++) {
          const mid = (low + high) / 2
          if ((sample(f, mid).width - nominal) * (end === 0 ? -1 : 1) < 0) low = mid
          else high = mid
        }
        const epsilon = 0.000001
        const a = sample(f, high - epsilon)
        const b = sample(f, high)
        const c = sample(f, high + epsilon)
        assert.ok(Math.abs(b.width - nominal) < 1e-8)
        for (const key of fields) {
          assert.ok(Math.abs((c[key] - 2 * b[key] + a[key]) / epsilon) < 0.15,
            `${key} has a velocity kink at the resting width`)
        }
        const endFrame = sample(f, 1)
        const previous = sample(f, 0.999)
        assert.ok(fields.every(key => Math.abs(endFrame[key] - previous[key]) < 0.002))
      }
    }
  }
})

test('pause, reversed release and top return use only fresh same-direction momentum', () => {
  for (const end of [0, 1]) {
    const f = fixture(end)
    for (let i = 0; i < 4; i++) f.scroll(600, 16)
    f.wait(100)
    f.motion.settle(f.ui)
    f.animator = f.animations[0]
    for (let i = 0; i <= 100; i++) assert.equal(Math.abs(sample(f, i / 100).strain), 0)
    f.animator.onFinish()
    assert.equal(f.motion.pose.openness, end)

    const r = arrival(end, 1200)
    const before = sample(r, 0.29)
    // Changes of direction by the native list's edge effect are not new gestures.
    r.scroll(1200, 16, 1 - end, 500, ScrollSource.FLING)
    assert.equal(r.animations.length, 1)
    r.scroll(187.5, 16, 1 - end)
    r.scroll(187.5, 16, 1 - end)
    assert.equal(r.motion.pose.openness, before.openness)
    r.scroll(187.5, 16, 1 - end)
    assert.ok(Math.abs(r.motion.pose.openness - before.openness) < 0.02)
    const newPose = r.motion.pose
    r.animator.onFinish()
    assert.equal(r.motion.pose, newPose, 'cancelled frame cannot reset a reversed drag')
    r.motion.settle(r.ui)
    r.animator = r.animations.at(-1)
    assert.ok(Math.abs(sample(r, 0).openness - newPose.openness) < 1e-12)
    assert.ok(Array.from({ length: 101 }, (_, i) => Math.abs(sample(r, i / 100).strain))
      .every(value => value === 0), 'opposite release must not use the reversed swipe speed')
  }
  const top = fixture(1)
  top.scroll(60, 16, 1, 0)
  top.animator = top.animations[0]
  assert.equal(sample(top, 0).openness, 0)
  assert.equal(sample(top, 1).openness, 1)
})

test('releasing a short reversal during the recoil does not cross the resting tip', () => {
  for (const end of [0, 1]) {
    const f = arrival(end, 1200)
    sample(f, 0.58)
    for (let i = 0; i < 3; i++) f.scroll(187.5, 16, 1 - end)
    const interrupted = f.motion.pose
    f.motion.settle(f.ui)
    f.animator = f.animations.at(-1)
    assert.equal(sample(f, 0).openness, interrupted.openness)
    assert.equal(sample(f, 0).strain, interrupted.strain)
    const stationary = sample(f, 1)
    let distance = Math.abs(sample(f, 0).width - stationary.width)
    for (let i = 1; i <= 100; i++) {
      const frame = sample(f, i / 100)
      assert.ok((frame.width - stationary.width) * (end === 0 ? -1 : 1) >= -1e-10)
      const next = Math.abs(frame.width - stationary.width)
      assert.ok(next <= distance + 1e-10)
      distance = next
    }
  }
})

test('a threshold crossing does not lock a high recoil if the user subsequently pauses or slows', () => {
  for (const end of [0, 1]) {
    const paused = arrival(end, 600)
    sample(paused, 0.12)
    paused.wait(100)
    paused.motion.settle(paused.ui)
    assert.equal(paused.animations.length, 1)
    assert.equal(Math.abs(sample(paused, 0.58).strain), 0)

    const slowed = arrival(end, 1200)
    sample(slowed, 0.12)
    for (let i = 0; i < 8; i++) slowed.scroll(60, 16)
    const normal = arrival(end, 60)
    const slowPeak = Math.abs(sample(normal, 0.58).strain)
    const slowedPeak = Math.abs(sample(slowed, 0.58).strain)
    assert.ok(slowedPeak > 0 && slowedPeak < 1.17 * slowPeak)
  }
})

test('matching release momentum on both sides of the threshold gives the same rebound', () => {
  for (const end of [0, 1]) {
    const peaks = []
    for (const sampleCount of [6, 7]) {
      const f = fixture(end)
      for (let i = 0; i < sampleCount; i++) f.scroll(600, 16)
      f.motion.settle(f.ui)
      f.wait(150)
      f.animator = f.animations[0]
      peaks.push(Math.abs(sample(f, 0.58).strain))
    }
    assert.ok(peaks[0] > 0)
    assert.ok(Math.abs(peaks[0] - peaks[1]) < 1e-10)
  }
})

test('a tiny movement after a pause cannot resurrect the previous fling', () => {
  for (const end of [0, 1]) {
    const peaks = []
    for (const gap of [79, 80]) {
      const f = arrival(end, 1200)
      f.wait(gap - 1)
      f.scroll(800, 1)
      f.motion.settle(f.ui)
      peaks.push(Math.abs(sample(f, 0.58).strain))
    }
    assert.ok(peaks.every(peak => peak < (end === 0 ? 0.05 : 0.024) * 0.03))
    assert.ok(Math.abs(peaks[0] - peaks[1]) < 0.0001)
  }
})

function maskAlpha(stops, position) {
  if (!stops) return 1
  const alpha = ([color]) => Number.parseInt(color.slice(1, 3), 16) / 255
  if (position <= stops[0][1]) return alpha(stops[0])
  for (let index = 1; index < stops.length; index++) {
    if (position <= stops[index][1]) {
      const left = stops[index - 1]
      const right = stops[index]
      const mix = (position - left[1]) / (right[1] - left[1])
      return alpha(left) * (1 - mix) + alpha(right) * mix
    }
  }
  return alpha(stops.at(-1))
}

test('fully expanded labels keep full alpha even at maximum text width', () => {
  const f = fixture(0)
  for (const width of [100, 326]) {
    f.geometry.preferredExpandedWidth = width
    for (const edge of [0, 1]) {
      f.motion.edge = edge
      for (const strain of [0, 0.014, 0.015, 0.016, 0.017, 0.024]) {
        f.motion.pose = { openness: 1, strain }
        const frame = f.geometry.frame
        assert.ok(frame.contentWidth > 0)
        assert.equal(frame.contentMask, undefined)
        assert.equal(frame.contentOpacity, 1)
      }
    }
  }
})

test('the half-open edge fades monotonically to transparent and leaves the text before it opaque', () => {
  const f = fixture(0)
  f.motion.pose = { openness: 0.5, strain: 0 }
  const frame = f.geometry.frame
  const width = frame.contentWidth
  const edge = frame.iconX - frame.contentX
  const positions = [edge - 16, edge - 8, edge - 4, edge, edge + 1]
  const alpha = positions.map(x => maskAlpha(frame.contentMask, x / width))
  assert.equal(alpha[0], 1)
  assert.ok(alpha[1] < 1 && alpha[1] > alpha[2] && alpha[2] > 0)
  assert.deepEqual(alpha.slice(-2), [0, 0])
})

test('the fade narrows continuously as the clip reaches either endpoint', () => {
  const { readLabelMask } = fixture(0)
  const width = 220
  for (const end of [1e-12, 0.1, 1, 3, 6, 12, 110, 218, 219, 219.5, 219.9]) {
    const stops = readLabelMask(width, 0, end)
    let previous = 0
    for (const [, position] of stops) {
      assert.ok(Number.isFinite(position) && position >= previous && position <= 1)
      previous = position
    }
    assert.equal(maskAlpha(stops, end / width), 0)
    assert.equal(maskAlpha(stops, (end + width) / (2 * width)), 0)
    if (end < 1) assert.ok(maskAlpha(stops, end / (2 * width)) > 0)
  }
  const feather = end => {
    const stops = readLabelMask(width, 0, end)
    return (stops[2][1] - stops[1][1]) * width
  }
  assert.ok(feather(110) > feather(218) && feather(218) > feather(219))
  assert.ok(feather(219.9) < 0.01)
  assert.equal(readLabelMask(0, 0, 0), undefined)
  assert.equal(readLabelMask(width, 0, 0), undefined)
  assert.equal(readLabelMask(width, 0, width), undefined)
  assert.equal(fixture(1).geometry.frame.contentOpacity, 0)
  const f = fixture(0)
  f.geometry.viewportWidth = 83
  f.geometry.leftInset = 13
  f.geometry.rightInset = 9
  for (const edge of [0, 1]) {
    f.motion.edge = edge
    const frame = f.geometry.frame
    assert.equal(frame.contentWidth, 0)
    assert.equal(frame.contentOpacity, 0)
    assert.equal(frame.contentMask, undefined)
    assert.equal(f.geometry.pixelFrame.left, edge === 0 ? 13 : 20)
  }
})

test('fixed edges share the same fade and hand changes keep the icon outside the visible text', () => {
  const f = fixture(0)
  for (const openness of [0.4, 0.5, 0.68, 0.9, 0.99, 1]) {
    f.motion.pose = { openness, strain: 0 }
    f.motion.edge = 1
    const right = f.geometry.frame
    f.motion.edge = 0
    const left = f.geometry.frame
    assert.deepEqual(left.contentMask, right.contentMask)
    assert.equal(left.contentOpacity, right.contentOpacity)
    for (const edge of [0.001, 0.15, 0.35, 0.49, 0.5, 0.51, 0.85, 0.999]) {
      f.motion.edge = edge
      const frame = f.geometry.frame
      const contact = (frame.iconX + (edge < 0.5 ? 54 : 0) - frame.contentX) / frame.contentWidth
      if (frame.contentOpacity > 0 && contact > 0 && contact < 1) {
        assert.ok(maskAlpha(frame.contentMask, contact) <= 1e-12)
      }
      for (const [index, [, position]] of (frame.contentMask ?? []).entries()) {
        assert.ok(position >= 0 && position <= 1)
        if (index > 0) assert.ok(position >= frame.contentMask[index - 1][1])
      }
    }
  }
  f.motion.pose = { openness: 0.68, strain: 0 }
  f.motion.edge = 0.15
  const visible = f.geometry.frame
  assert.ok(visible.contentOpacity > 0)
  assert.equal(maskAlpha(visible.contentMask, 80 / visible.contentWidth), 1)
})

test('an immediate reversal during fixed-left recoil keeps the leading glyph opaque within the reveal', () => {
  const f = arrival(0, 1200)
  f.motion.edge = 0
  f.animator.onFrame(0.58)
  f.motion.beginScroll()
  f.scroll(1000, 54, 1)
  const frame = f.geometry.frame
  assert.ok(f.motion.pose.strain < 0 && frame.contentOpacity > 0)
  assert.ok(frame.contentMask)
  assert.equal(maskAlpha(frame.contentMask, 0), 1)
})
