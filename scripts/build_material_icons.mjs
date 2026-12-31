// 仅供离线更新资源。使用方法和来源见 assets/material-icons/SOURCES.md。
import assert from 'node:assert/strict'
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { resolve } from 'node:path'

const [extensions, option] = process.argv.slice(2)
if (!extensions || (option && option !== '--check')) {
  throw new Error('用法：node scripts/build_material_icons.mjs <原版 port/extensions 目录> [--check]')
}
const require = createRequire(import.meta.url)
const { Resvg } = require('@resvg/resvg-js')
assert.equal(require('@resvg/resvg-js/package.json').version, '2.6.2')

const source = resolve(extensions, 'material-icon-theme')
const theme = JSON.parse(readFileSync(resolve(source, 'dist/material-icons.json'), 'utf8'))
const definitions = theme.iconDefinitions
const byteOrder = (a, b) => Buffer.compare(Buffer.from(a), Buffer.from(b))
const ids = Object.keys(definitions).sort(byteOrder)
assert.equal(ids.length, 1263, '请核对新主题的图标数和授权文件')

const rules = new Map()
function rule(section, key, id) {
  assert.match(key, /^[^\t\r\n]+$/)
  assert.ok(Object.hasOwn(definitions, id), `找不到图标：${section} / ${key} → ${id}`)
  const index = section + '\t' + key.toLowerCase()
  assert.ok(!rules.has(index), `重复规则：${index}`)
  rules.set(index, id)
}

function collect(section, value) {
  if (section === 'iconDefinitions' || section === 'hidesExplorerArrows') return
  if (section === 'light' || section === 'highContrast') {
    for (const [name, map] of Object.entries(value)) collect(section + '.' + name, map)
  } else if (typeof value === 'string') {
    rule(section, '*', value)
  } else {
    for (const [name, id] of Object.entries(value)) rule(section, name, id)
  }
}
for (const [section, value] of Object.entries(theme)) collect(section, value)

// 原版所有图标均提供 viewBox。固定外框，保留 SVG 默认等比居中和透明边距。
const pngs = []
const offsets = []
let offset = 0
for (const id of ids) {
  assert.match(id, /^[^\t\r\n]+$/)
  const path = resolve(source, 'dist', definitions[id].iconPath)
  const svg = readFileSync(path, 'utf8')
  assert.match(svg, /<svg\b[^>]*\bviewBox=/)
  assert.doesNotMatch(svg, /<svg\b[^>]*\s(?:width|height)=/)
  const sized = svg.replace(/<svg\b/, '<svg width="64" height="64"')
  const image = new Resvg(sized, { font: { loadSystemFonts: false } }).render()
  assert.equal(image.width, 64, id)
  assert.equal(image.height, 64, id)
  assert.ok(image.pixels.some((v, i) => i % 4 === 3 && v > 0), `透明空图：${id}`)
  const png = image.asPng()
  assert.equal(png[24], 8, id) // 每通道 8 位
  assert.equal(png[25], 6, id) // PNG RGBA
  offsets.push(`${id}\t${offset}\t${png.length}\n`)
  pngs.push(png)
  offset += png.length
}

const output = new URL('../assets/material-icons/', import.meta.url)
if (!option) mkdirSync(output, { recursive: true })
const rows = [...rules.keys()].sort(byteOrder).map(key => key + '\t' + rules.get(key) + '\n')
const files = {
  'icons.bin': Buffer.concat(pngs),
  'icons.tsv': Buffer.from(offsets.join('')),
  'rules.tsv': Buffer.from(rows.join('')),
  'NOTICE.txt': readFileSync(resolve(source, 'NOTICE.txt')),
  'LICENSE-klang.txt': readFileSync(resolve(extensions, 'klang/LICENSE.txt')),
}
for (const [name, bytes] of Object.entries(files)) {
  const url = new URL(name, output)
  if (option) assert.ok(bytes.equals(readFileSync(url)), `资源与原版编译结果不符：${name}`)
  else writeFileSync(url, bytes)
}
console.log(`已${option ? '校验' : '生成'} ${ids.length} 个图标、${rules.size} 条规则，PNG 共 ${offset} 字节`)
