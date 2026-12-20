// Tiptap 的 StarterKit 没有表格和公式节点。保留这些片段的可编辑源码，避免一次普通编辑压平表格、转义公式。
function paperMarkdownMarks(Mark) {
  return [
    Mark.create({
      name: 'underline',
      parseHTML: () => [{ tag: 'u' }],
      renderHTML: () => ['u', {}, 0],
      addStorage: () => ({ markdown: { serialize: { open: '<u>', close: '</u>' } } })
    }),
    Mark.create({
      name: 'paperMath',
      inclusive: false,
      parseHTML: () => [{ tag: 'span[data-paper-math]' }],
      renderHTML: () => ['span', { 'data-paper-math': '' }, 0],
      addStorage: () => ({ markdown: { serialize: { open: '', close: '', escape: false } } })
    })
  ]
}

function proseLines(text, transform) {
  let fence
  return text.split('\n').map(line => {
    const delimiter = /^(?:\s*>\s*)*\s*(`{3,}|~{3,})/.exec(line)?.[1]
    if (fence) {
      if (delimiter?.startsWith(fence)) fence = null
      return line
    }
    if (delimiter) { fence = delimiter; return line }
    return transform(line)
  }).join('\n')
}

function configurePaperMarkdown(md) {
  md.disable('table')
  // 在嵌套列表里，标题记号应属于同一个列表项，不能被拆到列表外。
  md.core.ruler.before('block', 'paperTopicHeading', state => {
    state.src = proseLines(state.src, line => line.replace(/^(\s*(?:[-*+]|\d+[.)]) +)(#{1,6} )/, '$1\\$2'))
  })
  md.inline.ruler.before('escape', 'paperMath', (state, silent) => {
    const { src, pos } = state
    let open = '', close = ''
    if (src[pos] === '$') open = close = src[pos + 1] === '$' ? '$$' : '$'
    else if (src.startsWith('\\(', pos)) { open = '\\('; close = '\\)' }
    else if (src.startsWith('\\[', pos)) { open = '\\['; close = '\\]' }
    else return false
    const end = src.indexOf(close, pos + open.length)
    if (end <= pos + open.length || end + close.length > state.posMax) return false
    const tex = src.slice(pos, end + close.length)
    if (open === '$' && tex.includes('\n')) return false
    if (!silent) {
      const token = state.push('html_inline', '', 0)
      token.content = '<span data-paper-math>' + md.utils.escapeHtml(tex).replace(/\n/g, '<br>') + '</span>'
    }
    state.pos = end + close.length
    return true
  })
}

function cleanSerializedMarkdown(md) {
  return proseLines(md || '', line => line
    .replace(/^(\\?\s*(?:\\?[-*+]|\d+[.)])\s+)\\\[([ xX])\\\]/, (_, marker, done) => marker.replace('\\-', '-') + '[' + done + ']')
    .replace(/^(\s*(?:[-*+]|\d+[.)]) +)\\(#{1,6} )/, '$1$2')
    .replace(/\\\|/g, '|')
    .replace(/(^|[^\\])\\$/, '$1'))
}
