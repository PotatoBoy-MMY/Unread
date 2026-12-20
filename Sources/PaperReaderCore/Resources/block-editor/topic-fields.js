// 两个视图共用的文本输入、选区、图片占位和格式操作。
(() => {
  'use strict'

  const paths = {
    outline: 'M8 5h12M8 12h12M8 19h12M3 5h.3M3 12h.3M3 19h.3',
    map: 'M3 12h5q3 0 3-3V7q0-3 3-3h6M8 12h12M8 12q3 0 3 3v2q0 3 3 3h6',
    collapse: 'M3 5h9M3 12h9M3 19h9M16 4l3 3 3-3M16 20l3-3 3 3',
    more: 'M4 12h.1M12 12h.1M20 12h.1',
    right: 'M9 6l6 6-6 6', left: 'M15 6l-6 6 6 6', close: 'M6 6l12 12M6 18L18 6',
    down: 'M6 9l6 6 6-6', plus: 'M4 12h16M12 4v16', minus: 'M4 12h16',
    fit: 'M4 9V4h5M15 4h5v5M20 15v5h-5M9 20H4v-5',
    palette: 'M12 2a10 10 0 0 0 0 20c2.6 0 3-1.9 2-3.4-1.4-2.2-.3-3.6 1.8-3.6H18c2.5 0 4-1.7 4-4C22 6.1 17.6 2 12 2ZM7 9h.4M12 6.5h.4M17 9h.4M6.5 14h.4',
    upArrow: 'M12 20V4M5 11l7-7 7 7', downArrow: 'M12 4v16M5 13l7 7 7-7',
    indent: 'M3 5h18M3 19h18M11 10h10M11 14h10M4 9l3 3-3 3',
    outdent: 'M3 5h18M3 19h18M11 10h10M11 14h10M7 9l-3 3 3 3',
    focus: 'M4 9V4h5M15 4h5v5M20 15v5h-5M9 20H4v-5M15 12a3 3 0 1 1-6 0 3 3 0 1 1 6 0',
    note: 'M4 4h16v13h-9l-5 4v-4H4zM8 9h8M8 13h5',
    box: 'M4 4h16v16H4z', check: 'M4 12l5 5L20 6',
    task: 'M20 12v7H4V4h11M9 10l3 3 9-9',
    image: 'M3 4h18v16H3zM3 16l5-5 4 4 3-3 6 6M17 8h.1',
    table: 'M3 4h18v16H3zM3 9h18M3 14h18M12 9v11',
    math: 'M19 6V4H5l7 8-7 8h14v-2',
    undo: 'M4 10h10a6 6 0 0 1 0 12h-3M10 4l-6 6 6 6',
    redo: 'M20 10H10a6 6 0 0 0 0 12h3M14 4l6 6-6 6',
    duplicate: 'M9 9h12v12H9zM5 15H3V3h12v2',
    trash: 'M3 6h18M9 6V3h6v3M6 6l1 15h10l1-15M10 10v7M14 10v7',
    keys: 'M2 5h20v14H2zM6 9h.2M10 9h.2M14 9h.2M18 9h.2M7 15h10',
    link: 'M10 13a4 4 0 0 0 6 0l4-4a4 4 0 0 0-6-6l-2 2M14 11a4 4 0 0 0-6 0l-4 4a4 4 0 0 0 6 6l2-2',
    code: 'M7 7l-5 5 5 5M17 7l5 5-5 5M14 4l-4 16'
  }

  function el(tag, className, text) {
    const element = document.createElement(tag)
    if (className) element.className = className
    if (text != null) element.textContent = text
    return element
  }

  function icon(name) {
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg')
    svg.setAttribute('viewBox', '0 0 24 24')
    svg.setAttribute('aria-hidden', 'true')
    svg.setAttribute('class', 'glyph ' + name)
    const path = document.createElementNS(svg.namespaceURI, 'path')
    path.setAttribute('d', paths[name])
    svg.append(path)
    return svg
  }

  function button(command, label, symbol, className) {
    const b = el('button', className)
    b.dataset.cmd = command
    b.title = label
    b.setAttribute('aria-label', label)
    if (symbol) b.append(icon(symbol))
    return b
  }

  function renderTitle(row) {
    const preview = el('div', 'rendered')
    preview.innerHTML = formatInlineMarkdownHtml(row.title)
    return preview
  }

  // 进入编辑时不把长串 Base64 放进输入框。临时短链接只在本次编辑期间有效。
  function editableText(value, input) {
    input.images = new Map()
    return value.replace(/(!\[[^\]\n]*\]\()(data:image\/[^)\s]+)\)/gi, (_, prefix, url) => {
      let alias = '图片' + (input.images.size + 1)
      while (value.includes('(' + alias + ')')) alias += '_'
      input.images.set(alias, url)
      return prefix + alias + ')'
    })
  }

  function sourceText(input, value = input.value) {
    if (!input.images?.size) return value
    return value.replace(/(!\[[^\]\n]*\]\()([^)\s]+)\)/g, (part, prefix, alias) =>
      input.images.has(alias) ? prefix + input.images.get(alias) + ')' : part)
  }

  function positionPopover(panel, rect, center = false) {
    panel.hidden = false
    const { width, height } = panel.getBoundingClientRect()
    const left = center ? rect.x + (rect.width - width) / 2 : rect.left
    const above = rect.top - 6 - height
    const below = rect.bottom + 6
    const top = (center && above > 4) || below + height > innerHeight ? above : below
    panel.style.left = Math.max(5, Math.min(innerWidth - width - 5, left)) + 'px'
    panel.style.top = Math.max(5, Math.min(innerHeight - height - 5, top)) + 'px'
  }

  class TopicFields {
    constructor(app) {
      this.app = app
      this.bar = document.getElementById('formatBar')
      for (const [cmd, name, text, glyph] of [
        ['bold', '加粗  ⌘B', 'B'], ['italic', '斜体  ⌘I', 'I'], ['underline', '下划线  ⌘U', 'U'],
        ['strike', '删除线  ⌘↵', 'S'], ['code', '行内代码  ⌥L', '', 'code'], ['link', '链接  ⌘K', '', 'link'],
        ['inlineMath', '行内公式', '$']
      ]) {
        const b = button(cmd, name, glyph, cmd)
        if (text) b.textContent = text
        this.bar.append(b)
      }
      this.bar.onmousedown = e => e.preventDefault()
      document.addEventListener('selectionchange', () => this.showFormats())
      document.addEventListener('mouseup', () => this.showFormats())
      document.addEventListener('keyup', () => this.showFormats())
    }

    get input() {
      const input = document.activeElement
      return input?.matches('textarea.topic-input') ? input : null
    }

    sourceSlice(input, start, end) {
      return sourceText(input, input.value.slice(start, end))
    }

    replaceSelection(input, text, before) {
      input.setRangeText(text, before.start, before.end, 'end')
      input.parentNode.dataset.measure = input.value
      this.app.acceptInput(input, sourceText(input), null, before)
      this.bar.hidden = true
    }

    selection(input = this.input) {
      return input ? {
        id: input.parentNode.dataset.id, field: input.parentNode.dataset.field,
        start: input.selectionStart, end: input.selectionEnd
      } : { id: this.app.active }
    }

    create(row, name, map = false) {
      const field = el('div', 'topic-field ' + name)
      field.dataset.id = row.id
      field.dataset.field = name
      if (!map && name === 'title' && !/[*~`$[\]]|<u>|\\\(/.test(row.title)) {
        this.edit(field, row)
      } else this.preview(field, row)
      return field
    }

    preview(field, row) {
      const title = field.dataset.field === 'title'
      const display = title ? renderTitle(row) : el('div', 'rendered note-body')
      if (!title) display.innerHTML = renderMarkdownPreview(row.note)
      if (title && !row.title) display.textContent = row.note ? '' : this.app.mode === 'map' ? '输入文字' : '新建主题'
      display.classList.toggle('placeholder', title && !row.title)
      field.removeAttribute('data-measure')
      field.replaceChildren(display)
      if (this.app.mode !== 'map') {
        display.tabIndex = 0
        display.setAttribute('role', 'textbox')
        display.setAttribute('aria-label', title ? '主题' : '备注')
        display.onkeydown = e => {
          if (e.key === 'Enter') {
            e.preventDefault()
            e.stopPropagation()
            this.focus({ id: row.id, field: field.dataset.field })
          }
        }
        display.onclick = e => {
          if (e.target.closest('a') || !getSelection().isCollapsed) return
          const range = document.caretRangeFromPoint?.(e.clientX, e.clientY)
          let start = row[field.dataset.field].length
          if (range && display.contains(range.startContainer)) {
            const text = range.startContainer.textContent
            const offset = row[field.dataset.field].indexOf(text)
            if (offset >= 0) start = offset + range.startOffset
          }
          this.focus({ id: row.id, field: field.dataset.field, start })
        }
      }
    }

    edit(field, row) {
      const name = field.dataset.field
      const input = el('textarea', 'topic-input')
      input.rows = 1
      input.spellcheck = false
      input.setAttribute('aria-label', name === 'title' ? '主题' : '备注')
      input.placeholder = name === 'note' ? '备注' : this.app.mode === 'map' ? '输入文字' : '新建主题'
      input.value = editableText(row[name], input)
      field.dataset.measure = input.value
      field.replaceChildren(input)
      input.onfocus = () => this.app.select(row.id)
      input.oninput = event => {
        field.dataset.measure = input.value
        this.app.acceptInput(input, sourceText(input), event)
      }
      input.onblur = () => {
        this.bar.hidden = true
        if (!field.isConnected || this.app.mode === 'map') return
        const current = this.app.tree?.get(row.id)
        if (!current) return
        if (name === 'note' && !current.note) field.remove()
        else if (name === 'note' || /[*~`$[\]]|<u>|\\\(/.test(current.title)) this.preview(field, current)
      }
      return input
    }

    focus({ id, field = 'title', start, end, scroll = true }) {
      const row = this.app.tree.get(id)
      const view = this.app.mode === 'map' ? this.app.map.view : this.app.outline
      const node = this.app.mode === 'map' ? this.app.map.nodes.get(id)
        : this.app.branches.get(id)?.branch.firstChild || view.querySelector('[data-topic="' + id + '"]')
      if (!node || !row) return
      let wrapper = node.querySelector('.topic-field.' + field)
      if (!wrapper) {
        wrapper = this.create(row, field)
        node.querySelector('.topic-text').append(wrapper)
      }
      const input = wrapper.querySelector('textarea') || this.edit(wrapper, row)
      input.focus({ preventScroll: true })
      const offset = start ?? input.value.length
      input.setSelectionRange(offset, end ?? offset)
      if (this.app.mode === 'map') this.app.map.relayout(id)
      else if (scroll) input.scrollIntoView({ block: 'nearest', inline: 'nearest' })
    }

    showFormats() {
      const input = this.input
      if (!input || input.selectionStart === input.selectionEnd || this.app.composing || !this.app.popup.hidden) {
        this.bar.hidden = true
        return
      }
      positionPopover(this.bar, input.getBoundingClientRect(), true)
    }

    format(command) {
      const input = this.input
      if (!input) return
      const pairs = {
        bold: ['**', '**'], italic: ['*', '*'], underline: ['<u>', '</u>'],
        strike: ['~~', '~~'], code: ['`', '`'], inlineMath: ['$', '$'], link: ['[', '](https://)']
      }
      const [left, right] = pairs[command]
      let { selectionStart: from, selectionEnd: to, value } = input
      if (command === 'strike' && from === to) { from = 0; to = value.length }
      let text = value.slice(from, to)
      const surrounds = value.slice(0, from).endsWith(left) && value.slice(to).startsWith(right)
      const contains = text.startsWith(left) && text.endsWith(right) && text.length >= left.length + right.length
      let a, b
      if (surrounds || contains) {
        if (contains) text = text.slice(left.length, -right.length)
        else { from -= left.length; to += right.length }
        input.setRangeText(text, from, to)
        a = from
        b = a + text.length
      } else {
        if (command === 'link' && !text) text = '链接'
        input.setRangeText(left + text + right, from, to)
        a = from + left.length
        b = a + text.length
        if (command === 'link') { a = b + 2; b = a + 8 }
      }
      input.setSelectionRange(a, b)
      input.dispatchEvent(new Event('input', { bubbles: true }))
      this.showFormats()
    }
  }

  Object.assign(PaperOutline, { el, button, icon, TopicFields, positionPopover })
})()
