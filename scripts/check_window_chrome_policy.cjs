const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')

const ROOT = path.resolve(__dirname, '..')
const ETS_ROOT = path.join(ROOT, 'entry/src/main/ets')

function walkEts(dir) {
  const results = []
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name)
    if (entry.isDirectory()) results.push(...walkEts(full))
    else if (entry.name.endsWith('.ets')) results.push(full)
  }
  return results
}

function rel(file) {
  return path.relative(ROOT, file).replace(/\\/g, '/')
}

const files = walkEts(ETS_ROOT)
const failures = []

for (const file of files) {
  const text = fs.readFileSync(file, 'utf8')
  const relative = rel(file)

  // 1. Disallow hard-coded `hideBottomBuilder: false` outside the shared policy module.
  if (relative !== 'entry/src/main/ets/model/WindowChromePolicy.ets') {
    const lines = text.split('\n')
    lines.forEach((line, index) => {
      if (/\bhideBottomBuilder\s*:\s*false\b/.test(line)) {
        failures.push(`${relative}:${index + 1}: hard-coded hideBottomBuilder: false (use compactDynamicHideTitleBar / WindowChromePolicy)`)
      }
    })
  }

  // 2. Every `.dynamicHideTitleBar(` call in Index.ets should be paired with `.bindToScrollable(` nearby.
  if (relative === 'entry/src/main/ets/pages/Index.ets') {
    const lines = text.split('\n')
    for (let i = 0; i < lines.length; i++) {
      if (lines[i].includes('.dynamicHideTitleBar(')) {
        const window = lines.slice(Math.max(0, i - 10), Math.min(lines.length, i + 12)).join('\n')
        if (!window.includes('.bindToScrollable(')) {
          failures.push(`${relative}:${i + 1}: .dynamicHideTitleBar( is missing a paired .bindToScrollable(`)
        }
      }
    }

    // 3. Every LibraryModernHeader mount must pass collapseAllChrome.
    for (let i = 0; i < lines.length; i++) {
      if (lines[i].includes('LibraryModernHeader({')) {
        const block = lines.slice(i, Math.min(lines.length, i + 20)).join('\n')
        if (!block.includes('collapseAllChrome:')) {
          failures.push(`${relative}:${i + 1}: LibraryModernHeader mount is missing collapseAllChrome`)
        }
      }
    }
  }
}

// 4. BottomBarDisplayMode must reuse WindowChromePolicy.isCompactChromeWindow.
const bottomBarSource = fs.readFileSync(path.join(ETS_ROOT, 'model/BottomBarDisplayMode.ets'), 'utf8')
assert.ok(
  bottomBarSource.includes('isCompactChromeWindow'),
  'BottomBarDisplayMode.ets must reuse isCompactChromeWindow from WindowChromePolicy.ets'
)

if (failures.length > 0) {
  console.error(failures.join('\n'))
  process.exit(1)
}
console.log(`Window chrome policy checks passed (${files.length} ArkTS files scanned).`)
