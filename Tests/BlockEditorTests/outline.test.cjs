const test = require('node:test')
const assert = require('node:assert/strict')
global.crypto ??= require('node:crypto').webcrypto
require('../../Sources/PaperReaderCore/Resources/block-editor/outline-tree.js')
require('../../Sources/PaperReaderCore/Resources/block-editor/outline-markdown.js')
const { topic, OutlineTree, readMarkdown, writeMarkdown, pastedTopics } = PaperOutline

const shape = rows => rows.map(({ depth, title, note, task, heading }) => [depth, title, note, task, heading])
const short = tree => tree.rows.map(row => ' '.repeat(row.depth) + row.title)
function checkRoundTrip(tree, original) {
  const output = writeMarkdown(tree.rows, original)
  assert.deepEqual(shape(readMarkdown(output).rows), shape(tree.rows), output)
  return output
}

test('heading and list structure preserves blocks and unchanged source bytes', () => {
  const intro = '---\r\ntitle: test\r\n---\r\n\r\n'
  const body = '# 综述\n\n$E=mc^2$\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\n' +
    '```python\n# hash\n- text\n```\n\n$$\n- x\n# fake\n$$\n\n' +
    '## 实验\n\n> [p.2](paperreader-page://2)\n\n1. 方案\n    + 数据\n2. [X] 复核\n\n' +
    '### 结果\n\n![图](data:image/png;base64,YWJj)\n\n# 结论\n'
  const md = intro + body.replaceAll('\n', '\r\n')
  const original = readMarkdown(md)
  const tree = new OutlineTree(original.rows)
  assert.deepEqual(short(tree), ['综述', ' 实验', '  方案', '   数据', '  复核', '  结果', '结论'])
  assert.ok(tree.rows[0].note.includes('```python\n# hash\n- text\n```'))
  assert.ok(tree.rows[1].note.includes('paperreader-page://2'))
  assert.ok(tree.rows[5].note.includes('data:image/png'))
  tree.folded.add(tree.rows[0].id)
  tree.focus(tree.rows[1].id)
  assert.equal(writeMarkdown(tree.rows, original), md)
  tree.update(tree.rows[2].id, { title: '方案一' })
  assert.equal(checkRoundTrip(tree, original), md.replace('方案', '方案一'))
  tree.update(tree.rows[1].id, { note: '译文\n\n> [p.8](paperreader-page://8)' })
  assert.ok(checkRoundTrip(tree, original).includes('paperreader-page://8'))
})

test('Enter and Tab continue, split, indent and move a whole branch', () => {
  const tree = new OutlineTree()
  const a = tree.rows[0].id
  tree.update(a, { title: '方法证据' })
  const b = tree.split(a, 2)
  tree.reposition(b, 'indent')
  const c = tree.add(b, 'child', '表格')
  const d = tree.add(b, 'after', '结论')
  tree.reposition(b, 'down')
  assert.deepEqual(short(tree), ['方法', ' 结论', ' 证据', '  表格'])
  tree.reposition(b, 'up')
  assert.deepEqual(short(tree), ['方法', ' 证据', '  表格', ' 结论'])
  tree.reposition(b, 'outdent')
  assert.deepEqual(short(tree), ['方法', ' 结论', '证据', ' 表格'])
  tree.move(b, a, 'child')
  tree.move(a, c, 'child')
  assert.deepEqual(short(tree), ['方法', ' 结论', ' 证据', '  表格'])
  tree.split(a, 2)
  assert.deepEqual(short(tree), ['方法', ' ', ' 结论', ' 证据', '  表格'])
  tree.folded.add(a)
  tree.split(a, 2)
  assert.deepEqual(tree.visible().map(row => row.title), ['方法', ''])
  tree.focus(b)
  tree.reposition(b, 'outdent')
  tree.move(c, d, 'before')
  tree.reposition(c, 'outdent')
  assert.deepEqual(tree.visible().map(row => row.title), ['证据', '表格'])
  assert.deepEqual(tree.path(c).map(row => row.title), ['方法', '证据', '表格'])
  checkRoundTrip(tree)
})

test('task, formatting and rich multiline notes survive edits and nested reordering', () => {
  const doc = readMarkdown('# 分析\n\n## 方法\n- 项一\n- 项二\n\n## 结论\n**重点**\n')
  const tree = new OutlineTree(doc.rows)
  const [, b, c, , e] = tree.rows
  tree.update(c.id, { task: true, note: '样本\n\n- 这仍是备注\n# 这不是标题\n> 参考\n[x]\n' })
  tree.move(b.id, e.id, 'child')
  const output = checkRoundTrip(tree, doc)
  assert.match(output, /\[x\] 项一/)
  assert.match(output, /\*\*重点\*\*/)
  const copy = tree.duplicate(b.id)
  assert.notEqual(copy, b.id)
  assert.equal(new Set(tree.rows.map(r => r.id)).size, tree.rows.length)
  tree.remove(b.id)
  assert.equal(writeMarkdown(tree.rows, doc), output)
})

test('shared undo coalesces typing, preserves notes and restores exact document', () => {
  const doc = readMarkdown('\n- A\n  - B\n    - C\n- D\n')
  const tree = new OutlineTree(doc.rows)
  const [a, b, c, d] = tree.rows
  const caret = { id: b.id, start: 1 }
  for (const title of ['B1', 'B12']) {
    tree.change(() => tree.update(b.id, { title }), caret, b.id)
  }
  tree.change(() => tree.update(b.id, { note: '注释' }), caret)
  tree.change(() => tree.merge(b.id), caret)
  assert.deepEqual(short(tree), ['AB12', ' C', 'D'])
  assert.equal(tree.get(a.id).note, '注释')
  assert.ok(tree.get(c.id))
  for (let i = 0; i < 3; i++) assert.equal(tree.undo(caret).id, b.id)
  assert.equal(writeMarkdown(tree.rows, doc), doc.text)
  tree.undo(caret, true)
  assert.equal(tree.get(b.id).title, 'B12')
  tree.change(() => tree.remove(d.id), caret)
  assert.equal(tree.future.length, 0)
})

test('paste accepts indented plain text and Markdown without flattening code', () => {
  const plain = pastedTopics('提问\n\t假设\n\t\t材料\n\t方法\n结论\n')
  assert.deepEqual(short(new OutlineTree(plain)), ['提问', ' 假设', '  材料', ' 方法', '结论'])
  const structured = pastedTopics('# 数据\n- [ ] 处理\n  - 子集\n## 指标\n```\n- x\n```')
  assert.deepEqual(short(new OutlineTree(structured)), ['数据', ' 处理', '  子集', ' 指标'])
  assert.equal(structured[1].task, false)
  checkRoundTrip(new OutlineTree(structured))
})

test('clearing all content and deleting a folded branch do not revive old text', () => {
  const doc = readMarkdown('# A\n- B\n  - C')
  const tree = new OutlineTree(doc.rows)
  const root = tree.rows[0].id
  tree.folded.add(root)
  tree.change(() => tree.remove(root), { id: root })
  assert.equal(writeMarkdown(tree.rows, doc), '')
  tree.undo({ id: tree.rows[0].id })
  assert.equal(writeMarkdown(tree.rows, doc), doc.text)
  assert.equal(tree.rows.length, 3)
})

test('literal delimiters cannot swallow the next topic on reopen', () => {
  for (const title of ['--', '- -', '---', '  1', '\tTab', '   ', '$$', '$$x$', '~~~', '```', '[ ] 字面量', '# 题', '\\text']) {
    const tree = new OutlineTree([topic(0, title), topic(1, '子'), topic(0, '二')])
    const saved = checkRoundTrip(tree)
    const doc = readMarkdown(saved)
    const reopened = new OutlineTree(doc.rows)
    reopened.update(reopened.rows[0].id, { title: '修订' })
    checkRoundTrip(reopened, doc)
    reopened.update(reopened.rows[0].id, { title: title })
    checkRoundTrip(reopened, doc)
  }
})

test('repeated edits after moving mixed headings and lists do not reuse a stale structure', () => {
  const doc = readMarkdown('# 题一\n\n- 甲\n  - 乙\n\n## 小节\n说明\n\n# 题二\n\n- 丙')
  const tree = new OutlineTree(doc.rows)
  let seed = 19
  const pick = arr => arr[(seed = (seed * 48271) % 2147483647) % arr.length]
  for (let i = 0; i < 180; i++) {
    const a = pick(tree.rows)
    const b = pick(tree.rows)
    const movement = pick(['before', 'after', 'child', 'up', 'down', 'indent', 'outdent'])
    const before = new Set(tree.rows.map(row => row.id))
    if (['before', 'after', 'child'].includes(movement)) tree.move(a.id, b.id, movement)
    else tree.reposition(a.id, movement)
    assert.deepEqual(new Set(tree.rows.map(row => row.id)), before)
    checkRoundTrip(tree, doc)
    tree.update(b.id, { title: '修改 ' + i, note: '第 ' + i + ' 个说明\n附图', task: i % 2 === 0 })
    checkRoundTrip(tree, doc)
    tree.update(b.id, { title: '修改 ' + i + '（续）' })
    checkRoundTrip(tree, doc)
  }
})
