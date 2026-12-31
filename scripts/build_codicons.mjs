// Offline companion to build_material_icons.mjs. No window captures or theme
// colors are inputs. Each size is rasterized directly from the bundled SVGs.
import assert from 'node:assert/strict'
import { readFileSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'

const require = createRequire(import.meta.url)
const { Resvg } = require('@resvg/resvg-js')
assert.equal(require('@resvg/resvg-js/package.json').version, '2.6.2')
assert.ok(process.argv.length === 2 || (process.argv.length === 3 && process.argv[2] === '--check'))
const source = readFileSync(new URL('../src/interfaces/codicon.k', import.meta.url), 'utf8')
const icons = new Map()
for (const [, name, literal] of source.matchAll(/^let SVG_(\w+): const u8\[:\] = (".*");$/gm)) {
  icons.set(name.replaceAll('_', ''), JSON.parse(literal))
}
const ordered = []
for (const [, name, id] of source.matchAll(/if kind == Codicon\.(\w+) \{ return (\d+); \}/g)) {
  const svg = icons.get(name.toUpperCase())
  assert.ok(svg && ordered[id] === undefined, name)
  ordered[id] = svg
}
assert.equal(icons.size, 24)
assert.equal(ordered.length, icons.size)
assert.ok(Array.from(ordered).every(Boolean))
const masks = []
for (const svg of ordered) {
  for (const width of [24, 32, 40, 48, 64, 80, 96]) {
    const image = new Resvg(svg, {
      fitTo: { mode: 'width', value: width },
      font: { loadSystemFonts: false },
    }).render()
    assert.equal(image.width, width)
    assert.equal(image.height, width)
    const mask = image.pixels.filter((_, i) => i % 4 === 3)
    assert.equal(mask.length, width * width)
    assert.ok(mask.some(a => a > 0) && mask.some(a => a === 0))
    masks.push(mask)
  }
}
const bytes = Buffer.concat(masks)
const output = new URL('../assets/codicons.bin', import.meta.url)
if (process.argv[2]) assert.ok(bytes.equals(readFileSync(output)), 'Rebuild assets/codicons.bin')
else writeFileSync(output, bytes)
console.log('Validated', masks.length, 'codicon masks,', bytes.length, 'bytes')
