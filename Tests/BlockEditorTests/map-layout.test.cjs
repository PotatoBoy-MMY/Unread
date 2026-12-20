const test = require('node:test')
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { join } = require('node:path')
global.crypto ??= require('node:crypto').webcrypto
require('../../Sources/PaperReaderCore/Resources/block-editor/outline-tree.js')
require('../../Sources/PaperReaderCore/Resources/block-editor/outline-markdown.js')
require('../../Sources/PaperReaderCore/Resources/block-editor/map-layout.js')
const { layoutMap, readMarkdown, OutlineTree } = PaperOutline
const sample = readFileSync(join(__dirname, 'research-map.md'), 'utf8')

function measure(tree) {
  return [{ id: null, level: 0, width: 118, height: 54 }, ...tree.visible().map(r => ({
    id: r.id, level: r.depth + 1, width: Math.min(220, 28 + r.title.length * 15),
    height: (r.depth ? 32 : 42) + (r.note ? 25 : 0) + (r.title.length > 13 ? 22 : 0)
  }))]
}

function verifyBoxes(result) {
  const nodes = [...result.nodes.values()]
  for (const [idx, n] of nodes.entries()) {
    assert.ok(n.x >= n.width / 2 && n.x + n.width / 2 <= result.width)
    assert.ok(n.y >= n.height / 2 && n.y + n.height / 2 <= result.height)
    for (const m of nodes.slice(idx + 1)) {
      assert.ok(Math.abs(n.x - m.x) > (n.width + m.width) / 2 ||
        Math.abs(n.y - m.y) > (n.height + m.height) / 2, 'Overlapping topics')
    }
  }
  assert.ok(result.paths.every(path => !/NaN|Infinity|undefined/.test(path.d)))
}

test('a single chain runs horizontally even in the narrow reader', () => {
  const tree = new OutlineTree(readMarkdown('- 1\n  - \n    - ').rows)
  for (const width of [280, 377, 1100]) {
    const result = layoutMap(measure(tree), 'logic', width)
    const nodes = [...result.nodes.values()]
    assert.equal(nodes.length, 4)
    assert.ok(nodes.every(n => n.y === nodes[0].y))
    assert.ok(nodes.slice(1).every((n, i) => n.x > nodes[i].x))
    assert.equal(result.paths.length, 3)
    verifyBoxes(result)
  }
})

test('six first-level branches share a trunk, follow outline order and point right', () => {
  const tree = new OutlineTree(readMarkdown(sample).rows)
  const result = layoutMap(measure(tree), 'logic', 900)
  assert.equal(result.nodes.size, 40)
  const root = result.nodes.get(null)
  assert.equal(root.children.length, 6)
  assert.equal(root.y, (root.children[0].y + root.children.at(-1).y) / 2)
  assert.equal(new Set(root.children.map(n => n.x - n.width / 2)).size, 1)
  assert.ok(result.paths.every(path => !/[CQ]/i.test(path.d)))
  assert.equal(result.paths[0].d.split('M').length - 1, 8)
  for (const n of result.nodes.values()) {
    if (n.level && n.children.length % 2) assert.equal(n.y, n.children[Math.floor(n.children.length / 2)].y)
    for (const [index, child] of n.children.entries()) {
      assert.ok(n.x + n.width / 2 < child.x - child.width / 2)
      if (index > 0) assert.ok(n.children[index - 1].y < child.y)
      if (n.children.length === 1) assert.equal(child.y, n.y)
    }
  }
  verifyBoxes(result)
})

test('balanced mode divides by visible branch size before and after folding', () => {
  const tree = new OutlineTree(readMarkdown(sample).rows)
  const sides = () => {
    const result = layoutMap(measure(tree), 'balanced', 900)
    verifyBoxes(result)
    return result.nodes.get(null).children.map(n => n.side)
  }
  assert.deepEqual(sides(), ['right', 'right', 'left', 'left', 'left', 'left'])
  tree.folded.add(tree.rows.find(r => r.title === '方法设计').id)
  assert.equal(tree.visible().length, 29)
  assert.deepEqual(sides(), ['right', 'right', 'right', 'left', 'left', 'left'])
})

test('variable size labels and notes never overlap in any orientation', () => {
  const items = measure(new OutlineTree(readMarkdown(sample).rows))
  for (const layout of ['logic', 'left', 'balanced', 'down']) {
    for (let i = 0; i < 35; i++) {
      const dims = items.map((node, j) => ({
        ...node, width: 36 + (i * 19 + j * 67) % 191, height: 27 + (i * 7 + j * 37) % 153
      }))
      const result = layoutMap(dims, layout, [280, 340, 1100][i % 3])
      verifyBoxes(result)
      const root = result.nodes.get(null)
      if (layout === 'left') assert.ok(root.children.every(n => n.x < root.x))
      if (layout === 'down') assert.ok(root.children.every(n => n.y > root.y))
    }
  }
})
