(() => {
  'use strict'
  const { button, el, pastedTopics, positionPopover } = PaperOutline
  const commands = {
    child: ['添加子主题', 'plus'], note: ['编辑备注', 'note', '⇧↵'], focus: ['聚焦主题', 'focus', '⌘]'],
    task: ['添加待办', 'box', '⌘⇧L'], complete: ['标记完成', 'task', '⌘⇧K'],
    up: ['上移', 'upArrow', '⌘⇧↑'], down: ['下移', 'downArrow', '⌘⇧↓'],
    indent: ['缩进', 'indent', 'Tab'], outdent: ['提升一级', 'outdent', '⇧Tab'],
    image: ['插入图片', 'image', '⌥↵'], table: ['插入表格', 'table', '⌘⌥T'], math: ['插入公式', 'math'],
    undo: ['撤销', 'undo', '⌘Z'], redo: ['重做', 'redo', '⌘⇧Z'],
    remove: ['删除主题', 'trash', '⌘⇧⌫'], duplicate: ['创建副本', 'duplicate', '⌘D'],
    shortcuts: ['快捷键', 'keys', '⌘/'], fold: ['折叠或展开', 'collapse', '⌘.'],
    back: ['返回上一级', 'left', '⌘['], foldAll: ['全部折叠或展开', 'collapse', '⌘⌥⇧.']
  }
  const formats = ['bold', 'italic', 'strike', 'underline', 'code', 'link', 'inlineMath']

  class TopicActions {
    constructor(app) {
      this.app = app
      this.dialog = document.getElementById('shortcutList')
      this.drag = new PaperOutline.TopicDrag(app)
      document.addEventListener('keydown', e => this.keyDown(e))
      document.addEventListener('click', e => this.click(e))
      document.addEventListener('pointerdown', e => {
        if (!e.target.closest('#popup,[data-cmd="more"],[data-cmd="context"]')) this.close()
      })
      document.addEventListener('mousedown', e => {
        if (e.target.closest('[data-cmd],#noteBar button')) e.preventDefault()
      })
      document.addEventListener('contextmenu', e => {
        const node = e.target.closest('[data-topic]')
        // 编辑文字时保留 WebKit 原生的剪切、复制和粘贴菜单。
        if (!node?.dataset.topic || e.target.closest('textarea,input')) return
        e.preventDefault()
        app.select(node.dataset.topic)
        this.menu('context', new DOMRect(e.clientX, e.clientY, 0, 0))
      })
      document.addEventListener('compositionstart', () => { app.composing = true })
      document.addEventListener('compositionend', () => {
        app.composing = false
        if (app.mode !== 'markdown' && app.dirty) app.changed()
      })
      document.addEventListener('beforeinput', e => {
        if (app.mode === 'markdown' || !e.target.matches('textarea.topic-input')) return
        if (e.inputType === 'historyUndo' || e.inputType === 'historyRedo') {
          e.preventDefault()
          app.undo(e.inputType === 'historyRedo')
        }
      })
      document.addEventListener('paste', e => this.paste(e))
      app.outline.onscroll = () => { this.close(); app.fields.bar.hidden = true }
      window.addEventListener('resize', () => this.close())
    }

    close() {
      this.app.popup.hidden = true
      this.menuName = null
    }

    click(e) {
      const app = this.app
      const mode = e.target.closest('#noteBar [data-mode]')
      if (mode) { app.switchTo(mode.dataset.mode); return }
      if (app.mode === 'markdown' || e.target.closest('a')) return
      const node = e.target.closest('[data-topic]')
      const control = e.target.closest('button[data-cmd]')
      if (node && !e.target.closest('textarea,input')) {
        const id = node.dataset.topic || null
        if (app.mode === 'map' && !control) app.finishMapEdit()
        app.select(id)
        if (app.mode === 'map' && !control) app.focusEditor()
      }
      if (control) {
        const cmd = control.dataset.cmd
        if (cmd === 'more' || cmd === 'context') this.menu(cmd, control.getBoundingClientRect())
        else if (cmd === 'crumb') app.focus(control.dataset.target || null)
        else this.execute(cmd)
      } else if (e.target === app.outline || e.target === app.page) {
        const end = app.page.querySelector('.append-topic')
        if (end && e.clientY >= end.getBoundingClientRect().top) this.execute('append')
      }
    }

    menu(name, rect) {
      if (this.menuName === name) { this.close(); return }
      const { popup, tree, active, mode } = this.app
      const row = tree.get(active)
      const root = active === tree.root
      const actions = name === 'more'
        ? ['undo', 'redo', null, 'child', ...(row ? ['note', 'task', 'image', 'table', 'math'] : []), null, 'shortcuts']
        : ['child', 'note', 'task', 'complete', root ? 'back' : 'focus', null,
          ...(root ? [] : ['up', 'down', 'indent', 'outdent', null, 'duplicate', 'remove'])]
      popup.replaceChildren()
      for (const cmd of actions) {
        if (!cmd) { popup.append(el('hr')); continue }
        let [text, glyph, shortcut] = commands[cmd]
        if (cmd === 'task' && row?.task != null) text = '移除待办'
        if (cmd === 'complete' && row?.task) text = '取消完成'
        if (cmd === 'child' && mode === 'map') shortcut = 'Tab'
        if (cmd === 'indent' && mode === 'map') shortcut = ''
        const b = button(cmd, text, glyph)
        b.setAttribute('role', 'menuitem')
        b.append(el('span', '', text))
        if (shortcut) b.append(el('kbd', '', shortcut))
        if (cmd === 'undo') b.disabled = !tree.past.length
        if (cmd === 'redo') b.disabled = !tree.future.length
        popup.append(b)
      }
      this.app.fields.bar.hidden = true
      this.menuName = name
      positionPopover(popup, rect)
      popup.scrollTop = 0
    }

    shortcuts() {
      const close = button('dismiss', '关闭', 'close')
      const header = el('header', '', '快捷键')
      header.append(close)
      this.dialog.replaceChildren(header)
      const rows = [
        ['新建主题', '↵'], ['导图确认改字', '↵'], ['导图添加子主题', 'Tab'],
        ['导图适合窗口', '⌘0'], ['大纲与导图切换', '⌘⌥⇧M'],
        ...['indent', 'outdent', 'note', 'task', 'complete', 'up', 'down', 'fold', 'foldAll', 'focus', 'back',
          'duplicate', 'remove', 'image', 'table'].map(cmd => [commands[cmd][0], commands[cmd][2]]),
        ['加粗 / 斜体 / 下划线', '⌘B / I / U'], ['删除线', '⌘↵'], ['标题 / 正文', '⌥1～4'],
        ['行内代码', '⌥L'], ['链接', '⌘K'], ['撤销 / 重做', '⌘Z / ⌘⇧Z']
      ]
      for (const [name, key] of rows) {
        const item = el('div', '', name)
        item.append(el('kbd', '', key))
        this.dialog.append(item)
      }
      this.dialog.showModal()
      this.dialog.scrollTop = 0
    }

    execute(cmd) {
      this.close()
      const app = this.app
      if (cmd === 'switch') { app.switchTo(app.mode === 'map' ? 'outline' : 'map'); return }
      if (app.mode === 'markdown') return
      const { map, tree, active: id, fields } = app
      const row = tree.get(id)
      const selection = fields.selection()
      const before = selection.id === id ? selection : { id }
      const change = (run, options = {}) => app.modify(run, { before, ...options })
      const update = values => change(() => tree.update(id, values), { position: before })
      if (document.activeElement?.matches('.document-title-input') && (cmd === 'undo' || cmd === 'redo')) {
        document.execCommand(cmd)
        return
      }
      if (formats.includes(cmd)) { fields.format(cmd); return }
      switch (cmd) {
        case 'dismiss': this.dialog.close(); return
        case 'shortcuts': this.shortcuts(); return
        case 'undo': case 'redo': app.undo(cmd === 'redo'); return
        case 'fit': map.controls.close(); map.fit(); return
        case 'centerMap': map.controls.close(); map.centerRoot(); return
        case 'zoomIn': map.zoom(map.scale * 1.2); return
        case 'zoomOut': map.zoom(map.scale / 1.2); return
        case 'actualSize': map.zoom(1); return
        case 'append': {
          const last = tree.visible().at(-1)
          if (last && !last.title && !last.note && !last.task && last.id !== tree.root) app.restore({ id: last.id }, true)
          else change(() => tree.add(tree.root, 'child'), { edit: true })
          return
        }
        case 'child': change(() => tree.add(id, 'child'), { edit: true }); return
        case 'after': change(() => tree.add(id, 'after'), { edit: true }); return
        case 'foldAll': case 'foldPeers': case 'fold': {
          const i = tree.index(id)
          const parent = tree.parent(i)
          const root = tree.index(tree.root)
          const limit = root < 0 ? tree.rows.length : tree.end(root)
          const targets = []
          for (let j = Math.max(0, root); j < limit; j++) {
            if (!tree.hasChildren(j)) continue
            if (cmd === 'foldAll' && j !== root || cmd === 'fold' && j === i ||
                cmd === 'foldPeers' && tree.parent(j) === parent) targets.push(tree.rows[j].id)
          }
          if (!targets.length) return
          const fold = targets.some(key => !tree.folded.has(key))
          for (const key of targets) {
            if (fold) tree.folded.add(key)
            else tree.folded.delete(key)
          }
          const hiddenBy = tree.path(id).slice(0, -1).find(p => tree.folded.has(p.id))
          if (hiddenBy) app.active = hiddenBy.id
          app.render()
          if (app.active) app.restore(hiddenBy ? { id: app.active } : before)
          return
        }
        case 'back': {
          if (tree.root) app.focus(tree.rows[tree.parent(tree.index(tree.root))]?.id || null)
          return
        }
      }
      if (!row) return
      switch (cmd) {
        case 'focus': if (tree.root === id) this.execute('back'); else app.focus(id); break
        case 'note': app.edit(before.field === 'note' ? 'title' : 'note'); break
        case 'task': update({ task: row.task == null ? false : null }); break
        case 'complete': update({ task: !row.task }); break
        case 'image': app.pendingImage = id; app.post('requestImage', {}); break
        case 'table': case 'math': {
          const value = cmd === 'table' ? '| 列1 | 列2 |\n| --- | --- |\n| 内容 | 内容 |' : '$$\nE = mc^2\n$$'
          const note = [row.note, value].filter(Boolean).join('\n\n')
          change(() => tree.update(id, { note }), { position: { id, field: 'note' }, edit: true })
          break
        }
        case 'remove': change(() => tree.remove(id)); break
        case 'duplicate': change(() => tree.duplicate(id)); break
        case 'up': case 'down': case 'indent': case 'outdent':
          change(() => tree.reposition(id, cmd), { position: before })
          break
      }
    }

    keyDown(e) {
      const app = this.app
      if (e.defaultPrevented || app.mode === 'markdown' || e.isComposing || e.keyCode === 229 ||
          app.composing || e.target.tagName === 'INPUT' || this.dialog.open) return
      const { tree, active: id, fields } = app
      const isMap = app.mode === 'map'
      const input = fields.input
      const row = tree.get(id)
      const key = e.key
      const mod = e.metaKey || e.ctrlKey
      const stop = () => { e.preventDefault(); e.stopPropagation() }
      const run = cmd => { stop(); this.execute(cmd) }
      if (key === 'Escape') {
        if (isMap && app.map.controls.close()) { stop(); return }
        if (this.drag.cancel()) { stop(); return }
        if (!app.popup.hidden) { stop(); this.close(); return }
        if (!fields.bar.hidden) { stop(); input?.setSelectionRange(input.selectionEnd, input.selectionEnd); fields.bar.hidden = true; return }
        if (isMap && input) { stop(); app.finishMapEdit(); return }
        if (input?.parentNode.dataset.field === 'note') { run('note'); return }
        if (tree.root) run('back')
        return
      }
      if (!app.popup.hidden && ['ArrowUp', 'ArrowDown', 'Enter'].includes(key)) {
        stop()
        const items = Array.from(app.popup.querySelectorAll('button:enabled'))
        const index = items.findIndex(b => b.classList.contains('highlight'))
        if (key === 'Enter') { items[Math.max(index, 0)]?.click(); return }
        const next = key === 'ArrowDown' ? index + 1 : index < 0 ? items.length - 1 : index - 1
        items[index]?.classList.remove('highlight')
        const item = items[(next + items.length) % items.length]
        item.classList.add('highlight')
        item.scrollIntoView({ block: 'nearest' })
        return
      }
      if (mod) {
        const cmd = e.altKey && e.shiftKey ? { KeyM: 'switch', Period: 'foldAll' }
          : e.altKey ? { KeyT: 'table' }
          : e.shiftKey ? { KeyL: 'task', KeyK: 'complete', KeyZ: 'redo', ArrowUp: 'up', ArrowDown: 'down', Period: 'foldPeers', Backspace: 'remove' }
          : { KeyZ: 'undo', KeyY: 'redo', KeyB: 'bold', KeyI: 'italic', KeyU: 'underline', KeyK: 'link',
              KeyD: 'duplicate', Enter: 'strike', Period: 'fold', BracketRight: 'focus', BracketLeft: 'back', Slash: 'shortcuts' }
        if (isMap && !app.map.hasSelection && cmd[e.code] === 'remove') { stop(); return }
        if (cmd[e.code]) { run(cmd[e.code]); return }
        if (isMap && ['Equal', 'Minus', 'Digit0'].includes(e.code)) {
          run(e.code === 'Digit0' ? 'fit' : e.code === 'Equal' ? 'zoomIn' : 'zoomOut')
        }
        return
      }
      if (e.altKey) {
        if (key === 'Enter') run('image')
        else if (e.code === 'Period') run('fold')
        else if (e.code === 'KeyL') run('code')
        else if (/^Digit[1-4]$/.test(e.code)) { stop(); app.heading(Number(e.code.at(-1))) }
        return
      }
      if (key === 'Tab' && (input || isMap)) { run(e.shiftKey ? 'outdent' : isMap ? 'child' : 'indent'); return }
      if (key === 'Enter' && e.shiftKey && (input || isMap)) { run('note'); return }
      if (isMap && !input) {
        if (key === 'Enter') run('after')
        else if ((key === 'Backspace' || key === 'Delete') && app.map.hasSelection) run('remove')
        else if (key.startsWith('Arrow')) { stop(); app.map.navigate(key) }
        else if (key === 'F2' || key === ' ') { stop(); row ? app.edit('title', true) : app.editTitle() }
        else if (key.length === 1 && row) {
          app.edit('title', true)
          if (fields.input) {
            stop()
            fields.input.value = key
            fields.input.dispatchEvent(new Event('input', { bubbles: true }))
          }
        }
        return
      }
      if (!input || !row) return
      const { field, start, end } = fields.selection()
      if (field === 'note') {
        if (!input.value && key === 'Backspace') run('note')
        return
      }
      if (key === 'Enter') {
        stop()
        if (isMap) app.finishMapEdit()
        else app.modify(() => tree.split(id, start, end))
      } else if (key === 'Backspace' && start === 0 && end === 0 && !isMap) {
        stop()
        if (!row.title && !row.note && !tree.hasChildren(tree.index(id))) this.execute('remove')
        else app.modify(() => tree.merge(id))
      } else if (!isMap && !e.shiftKey && start === end && ['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'].includes(key)) {
        const prev = key === 'ArrowUp' || key === 'ArrowLeft'
        const vertical = key === 'ArrowUp' || key === 'ArrowDown'
        const single = input.clientHeight <= Math.ceil(parseFloat(getComputedStyle(input).lineHeight)) + 1
        if (!(single && vertical) && start !== (prev ? 0 : input.value.length)) return
        const visible = tree.visible()
        const neighbor = visible[visible.findIndex(r => r.id === id) + (prev ? -1 : 1)]
        if (neighbor) {
          stop()
          fields.focus({ id: neighbor.id, start: vertical ? Math.min(start, neighbor.title.length) : prev ? undefined : 0 })
        }
      }
    }

    paste(e) {
      const app = this.app
      if (e.defaultPrevented || app.mode === 'markdown' || !e.clipboardData || app.composing) return
      // PDF 和网页的剪贴板可能同时带文字与预览图，优先使用原文。
      const text = e.clipboardData.getData('text/plain')
      if (text) {
        if (this.pasteText(text)) e.preventDefault()
        return
      }
      if (!app.fields.input) return
      const image = Array.from(e.clipboardData.files || []).find(file => /^image\/(png|jpeg|webp|gif)$/i.test(file.type))
      if (image) {
        e.preventDefault()
        if (image.size > 3 * 1024 * 1024) { app.showError('图片过大，请使用“插入图片”压缩后添加。'); return }
        const reader = new FileReader(), session = app.session, id = app.active
        reader.onload = () => {
          if (app.session !== session || app.mode === 'markdown' || !app.tree.get(id)) return
          app.pendingImage = id
          app.insertImage(reader.result)
        }
        reader.onerror = () => { if (app.session === session) app.showError('无法读取剪贴板图片。') }
        reader.readAsDataURL(image)
      }
    }

    // 原生快捷键和 WebKit paste 事件走同一条路径，只在成功接管时阻止默认粘贴。
    pasteText(raw) {
      const app = this.app
      if (!raw || app.mode === 'markdown' || app.composing || this.dialog.open) return false
      const text = raw.replace(/\r\n?/g, '\n')
      const target = document.activeElement
      if (target.matches('.document-title-input')) {
        target.setRangeText(text.replace(/\n/g, ' '), target.selectionStart, target.selectionEnd, 'end')
        return true
      }
      if (app.mode === 'map' && target === app.map.view && app.active) app.edit('title')
      if (app.mode === 'outline' && target.matches('.topic-field .rendered')) {
        const { id, field } = target.parentNode.dataset
        app.fields.focus({ id, field })
      }
      const { input } = app.fields
      if (!input) return false
      const before = app.fields.selection(input)
      const { id, field, start, end } = before
      const { tree } = app
      const row = tree.get(id)
      if (!row) return false
      if (field === 'note' || !text.includes('\n')) {
        app.fields.replaceSelection(input, text, before)
        return true
      }
      const rows = pastedTopics(text)
      if (!rows.length) return false
      const index = tree.index(id)
      const first = rows[0], last = rows.at(-1)
      first.title = app.fields.sourceSlice(input, 0, start) + first.title
      const caret = last.title.length
      last.title += app.fields.sourceSlice(input, end)
      app.modify(() => {
        tree.update(id, { title: first.title, heading: first.heading || row.heading, task: first.task ?? row.task,
          note: [row.note, first.note].filter(Boolean).join('\n\n') })
        let boundary = rows.findIndex((r, i) => i > 0 && !r.depth)
        if (boundary < 0) boundary = rows.length
        const adjust = r => ({ ...r, depth: r.depth + row.depth })
        if (boundary > 1) tree.insert(index + 1, rows.slice(1, boundary).map(adjust))
        if (boundary < rows.length) {
          const peers = rows.slice(boundary).map(adjust)
          if (id === tree.root) peers.forEach(r => r.depth++)
          tree.insert(tree.end(index), peers)
        }
        tree.folded.delete(id)
      }, { before, position: { id: last === first ? id : last.id, start: caret }, edit: true })
      return true
    }
  }

  PaperOutline.TopicActions = TopicActions
})()
