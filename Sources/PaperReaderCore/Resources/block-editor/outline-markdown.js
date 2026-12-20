// 保留原始 Markdown 片段。仅浏览时直接返回原文，改标题时沿用原段落、空行与列表标记。
(() => {
  'use strict'
  const { topic } = PaperOutline
  const item = /^([ \t]*)([-+*]|\d{1,9}[.)])([ \t]+|$)(.*)$/
  const heading = /^( {0,3})(#{1,6})(?:[ \t]+|$)(.*)$/
  const task = /^\[([ xX])\](?:[ \t]+|$)(.*)$/
  const width = s => s.replace(/\t/g, '    ').length
  const plans = new WeakMap()
  // 转义可能被识别为待办、标题、分隔线或未闭合围栏的字面标题。
  const needsEscape = title => /^(?:\\|\s|#{1,6}(?:\s|$)|\[[ xX]\](?:\s|$)|(?:-\s*){2,}$|`{3,}|~{3,})/.test(title) ||
    (title.startsWith('$$') && !title.includes('$$', 2))
  const isBlock = text => /^(?:>|!\[|`{3,}|~{3,}|\$\$|\\\[|\||(?:[-*_]\s*){3,}$)/.test(text.trimStart())
  const unindent = (line, count) => {
    let i = 0
    while (count > 0 && (line[i] === ' ' || line[i] === '\t')) count -= line[i++] === '\t' ? 4 : 1
    return line.slice(i)
  }

  // 忽略代码围栏、块公式内部的伪标题及列表。
  function fenceEnd(text) {
    const trimmed = text.trim()
    const fence = /^(`{3,}|~{3,})/.exec(trimmed)?.[1]
    if (fence) return new RegExp('^\\s*' + fence[0] + '{' + fence.length + ',}\\s*$')
    if (trimmed.startsWith('$$') && !trimmed.slice(2).includes('$$')) return /\$\$\s*$/
    if (trimmed.startsWith('\\[') && !trimmed.includes('\\]')) return /\\\]\s*$/
    return null
  }

  function readMarkdown(text) {
    const eol = text.includes('\r\n') ? '\r\n' : '\n'
    const lines = text.replace(/\r\n?/g, '\n').split('\n')
    const rows = [], headings = [], indents = []
    let current, fence, start = 0
    // YAML 元信息不是主题，不随主题移动。
    if (lines[0] === '---') {
      const end = lines.findIndex((line, i) => i > 0 && /^(---|\.\.\.)$/.test(line))
      if (end > 0) start = end + 1
    }
    while (start < lines.length && !lines[start].trim()) start++
    const prefix = lines.slice(0, start)
    function finish() {
      if (!current) return
      const { row, kind, raw, continuation, escaped } = current
      const rest = raw.slice(kind === 'block' ? 0 : 1)
      let first = 0, last = rest.length
      while (first < last && !rest[first].trim()) first++
      if (first === last) first = 0
      while (last > first && !rest[last - 1].trim()) last--
      let body = rest.slice(first, last)
      if (kind === 'list') {
        body = body.map(line => unindent(line, continuation))
        if (body.every(line => /^>( |$)/.test(line))) body = body.map(line => line.replace(/^> ?/, ''))
      }
      row.note = body.join('\n')
      row.source = {
        ...row, kind, continuation, escaped, line: raw[0],
        lead: rest.slice(0, first), trailing: rest.slice(last), raw: raw.join('\n')
      }
      rows.push(row)
    }

    for (let i = start; i < lines.length; i++) {
      const line = lines[i]
      if (fence) {
        current.raw.push(line)
        if (fence.test(line)) fence = null
        continue
      }
      if (!line.trim()) {
        current?.raw.push(line)
        continue
      }
      const h = heading.exec(line)
      const li = !/^(?:[-*_]\s*){3,}$/.test(line.trim()) && item.exec(line)
      if (h) {
        finish()
        const level = h[2].length
        while (headings.length && headings.at(-1) >= level) headings.pop()
        const row = topic(headings.length, h[3])
        row.heading = level
        headings.push(level)
        indents.length = 0
        current = { row, kind: 'heading', raw: [line] }
      } else if (li) {
        finish()
        const indent = width(li[1])
        while (indents.length && indents.at(-1) >= indent) indents.pop()
        const row = topic(headings.length + indents.length, li[4])
        const check = task.exec(row.title)
        if (check) {
          row.task = check[1] !== ' '
          row.title = check[2]
        }
        const style = heading.exec(row.title)
        if (style) {
          row.heading = style[2].length
          row.title = style[3]
        }
        const escaped = row.title.startsWith('\\') && needsEscape(row.title.slice(1))
        if (escaped) row.title = row.title.slice(1)
        indents.push(indent)
        current = { row, kind: 'list', raw: [line], indent, escaped, continuation: indent + li[2].length + (width(li[3]) || 1) }
        if (!escaped) fence = fenceEnd(row.title)
      } else {
        const indent = width(/^\s*/.exec(line)[0])
        const outsideList = current?.kind === 'list' && indent <= current.indent &&
          (!current.raw.at(-1).trim() || isBlock(line))
        if (!current || outsideList) {
          finish()
          indents.length = 0
          const block = isBlock(line) || (line.includes('|') && /^\s*\|?[\s:|-]*-+[\s:|-]*\|/.test(lines[i + 1] || ''))
          current = { row: topic(headings.length, block ? '' : line), kind: block ? 'block' : 'text', raw: [line] }
        } else current.raw.push(line)
        fence = fenceEnd(line)
      }
    }
    finish()
    if (!rows.length) rows.push(topic())
    return { rows, text, prefix: start === lines.length && !text.trim() ? [] : prefix, eol }
  }

  function asList(row, depth) {
    const indent = '  '.repeat(depth)
    const check = row.task == null ? '' : row.task ? '[x] ' : '[ ] '
    const style = row.heading ? '#'.repeat(row.heading) + ' ' : ''
    const title = (needsEscape(row.title) ? '\\' : '') + row.title
    const lines = [indent + '- ' + check + style + title]
    // 标准 Markdown 嵌套引用区分多行描述与真正的子主题。
    if (row.note) {
      for (const line of row.note.split('\n')) lines.push(indent + '  > ' + line)
    }
    return lines.join('\n')
  }

  function originalBlock(row) {
    const s = row.source
    if (!s || row.depth !== s.depth || row.heading !== s.heading || row.task !== s.task) return null
    if (row.title === s.title && row.note === s.note) return s.raw
    if (s.kind === 'list' && row.title !== s.title && (s.escaped || needsEscape(row.title))) return null
    if (s.kind === 'block' && row.title) return null
    if (s.kind === 'text' && (!row.title || heading.test(row.title) || item.test(row.title))) return null
    const lines = []
    if (s.kind !== 'block') {
      const prefix = s.line.slice(0, s.line.length - s.title.length)
      const gap = !s.title && prefix && !/\s$/.test(prefix) ? ' ' : ''
      lines.push(row.title === s.title ? s.line : prefix + gap + row.title)
    }
    if (s.kind !== 'block' && row.note === s.note) return lines[0] + s.raw.slice(s.line.length)
    if (row.note) {
      lines.push(...s.lead)
      for (const line of row.note.split('\n')) {
        lines.push(s.kind === 'list' ? ' '.repeat(s.continuation) + '> ' + line : line)
      }
    }
    lines.push(...s.trailing)
    return lines.join('\n')
  }

  function writeMarkdown(rows, original) {
    if (original?.rows === rows) return original.text
    const first = rows[0]
    if (rows.length === 1 && !first.title && !first.note && first.task == null && !first.heading) {
      return (original?.prefix || []).join(original?.eol || '\n')
    }
    const plan = plans.get(original)
    let stable = plan?.rows.length === rows.length
    const parts = []
    let listBase = 0, verify = false
    for (let i = 0; i < rows.length; i++) {
      const row = rows[i]
      if (stable && plan.rows[i] !== row) {
        const prev = plan.rows[i]
        stable = prev.id === row.id && row.depth === prev.depth && row.heading === prev.heading && row.task === prev.task &&
          (!row.source || row.source.kind === 'list') && !needsEscape(row.title) && !needsEscape(prev.title)
      }
      const saved = originalBlock(row)
      if (row.source?.kind === 'heading' && saved !== null) listBase = row.depth + 1
      if (saved === null) {
        listBase = Math.min(listBase, row.depth)
        parts.push(asList(row, row.depth - listBase))
      } else parts.push(saved)
      if (original?.rows[i]?.id !== row.id || row.source?.depth !== row.depth || row.source?.title !== row.title ||
          row.source?.note !== row.note || row.source?.heading !== row.heading || row.source?.task !== row.task) verify = true
    }
    const join = blocks => {
      const text = (original?.prefix || []).concat(blocks).join('\n')
      return original?.eol === '\r\n' ? text.replace(/\n/g, '\r\n') : text
    }
    // 连续输入时层级不变，复用上次校验结果，避免每个按键重建整篇文档。
    let forceLists = stable && plan.forceLists
    // 移动标题和列表后，Markdown 的隐式层级可能变化。仅在无法表达当前树时转为嵌套列表。
    if (original && !stable && (verify || rows.length !== original.rows.length) && rows.some(row => row.source)) {
      const check = readMarkdown(join(parts)).rows
      forceLists = check.length !== rows.length || !rows.every((row, i) =>
        ['depth', 'title', 'note', 'task', 'heading'].every(key => row[key] === check[i][key]))
    }
    if (original) plans.set(original, { rows, forceLists })
    return join(forceLists ? rows.map(row => asList(row, row.depth)) : parts)
  }

  function pastedTopics(text) {
    const lines = text.replace(/\r\n?/g, '\n').replace(/\n+$/, '').split('\n')
    if (lines.some(line => heading.test(line) || item.test(line) || isBlock(line))) {
      return readMarkdown(lines.join('\n')).rows.map(({ source, ...row }) => row)
    }
    const levels = []
    return lines.filter(line => line.trim()).map(line => {
      const indent = width(/^\s*/.exec(line)[0])
      while (levels.length && levels.at(-1) >= indent) levels.pop()
      levels.push(indent)
      return topic(levels.length - 1, line.trimStart())
    })
  }

  Object.assign(PaperOutline, { readMarkdown, writeMarkdown, pastedTopics })
})()
