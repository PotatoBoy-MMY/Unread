(() => {
  'use strict'
  const { OutlineTree, readMarkdown, writeMarkdown, el, icon, button, TopicFields, MindMap } = PaperOutline

  // 保留未变的输入控件及其原生选区。只移动有变化的兄弟节点。
  function reconcile(parent, children) {
    const keep = new Set(children)
    for (let node = parent.firstChild; node;) {
      const next = node.nextSibling
      if (!keep.has(node)) node.remove()
      node = next
    }
    let cursor = parent.firstChild
    for (const child of children) {
      if (child === cursor) cursor = cursor.nextSibling
      else parent.insertBefore(child, cursor)
    }
  }

  class NoteWorkspace {
    constructor(rich) {
      this.rich = rich
      this.mode = 'markdown'
      this.outline = document.getElementById('outlineView')
      this.page = document.getElementById('outlinePage')
      this.branches = new Map()
      this.crumbs = document.getElementById('breadcrumbs')
      this.popup = document.getElementById('popup')
      this.fields = new TopicFields(this)
      this.map = new MindMap(this)
      this.actions = new PaperOutline.TopicActions(this)
      document.querySelectorAll('[data-icon]').forEach(slot => slot.replaceWith(icon(slot.dataset.icon)))
    }

    post(name, body) {
      window.webkit?.messageHandlers?.[name]?.postMessage({ ...body, session: this.session })
    }

    load(md, options = {}) {
      const same = options.key && this.key === options.key
      const previous = same ? this.tree : null
      const mode = same ? this.mode : options.mode || (md ? 'markdown' : 'outline')
      if (!same) this.map.controls.load(options)
      this.key = options.key
      this.session = options.session || ''
      this.title = options.title || '笔记'
      this.canRename = !!options.canRename
      this.composing = false
      this.pendingImage = null
      this.branches.clear()
      this.lastSelection = null
      this.actions.drag.cancel()
      if (this.actions.dialog.open) this.actions.dialog.close()
      this.actions.close()
      this.showError('')
      this.tree = null
      this.active = null
      this.richText = null
      this.current = md
      this.outline.scrollTop = same ? this.outline.scrollTop : 0
      this.installView(mode, previous)
      if (options.autofocus && mode === 'outline') this.focusEditor()
    }

    markdown() {
      if (this.mode === 'markdown') return this.rich.read()
      if (this.dirty) {
        this.current = writeMarkdown(this.tree.rows, this.original)
        this.dirty = false
      }
      return this.current
    }

    markdownChanged() {
      this.tree = null
      this.original = null
      this.richText = this.rich.read()
      this.notify(this.richText)
    }

    notify(markdown) {
      if (markdown.length > 10_000_000) {
        this.showError('笔记过大，自动保存已暂停。请缩小图片或导出备份。')
        return
      }
      this.showError('')
      this.post('contentChange', { markdown })
    }

    showError(message) {
      const error = document.getElementById('noteError')
      error.textContent = message
      error.hidden = !message
    }

    switchTo(mode) {
      if (mode === this.mode || !['outline', 'map', 'markdown'].includes(mode)) return
      if (this.fields.input) this.lastSelection = this.fields.selection()
      this.current = this.markdown()
      this.installView(mode)
      if (mode === 'map') this.map.view.focus({ preventScroll: true })
      if (mode === 'outline' && this.active) {
        if (this.lastSelection?.id === this.active) this.fields.focus(this.lastSelection)
        else this.branches.get(this.active)?.branch.firstChild.scrollIntoView({ block: 'nearest' })
      }
      this.post('modeChanged', { mode })
    }

    installView(mode, previous) {
      this.actions.close()
      this.map.controls.close()
      this.fields.bar.hidden = true
      this.mode = mode
      this.dirty = false
      document.body.dataset.mode = mode
      this.outline.hidden = mode !== 'outline'
      this.map.view.hidden = mode !== 'map'
      this.crumbs.hidden = true
      document.getElementById('mathLivePreview').classList.remove('visible')
      document.querySelectorAll('#noteBar [data-mode]').forEach(b => {
        b.setAttribute('aria-pressed', String(b.dataset.mode === mode))
      })
      if (mode === 'markdown') {
        if (this.richText !== this.current) this.rich.load(this.current)
        this.richText = this.current
        return
      }
      if (!this.tree) {
        this.original = readMarkdown(this.current)
        this.tree = new OutlineTree(this.original.rows)
        // 阅读器追加摘录时保留前面未改动的主题的浏览位置。
        if (previous) {
          this.tree.rows.forEach((row, i) => {
            const old = previous.rows[i]
            if (old && row.title === old.title && row.depth === old.depth) row.id = old.id
          })
          this.tree.folded = previous.folded
          this.tree.root = this.tree.get(previous.root)?.id ?? null
        }
        this.active = this.tree.root || this.tree.rows[0].id
      }
      this.render(true)
    }

    setTitle(title) {
      if (!title || this.title === title) return
      this.title = title
      document.querySelectorAll('.document-name').forEach(element => { element.textContent = title })
      if (this.tree && this.mode !== 'markdown') this.breadcrumbs()
    }

    editTitle() {
      if (!this.canRename || this.tree.root) return
      const doc = (this.mode === 'map' ? this.map.view : this.page).querySelector('.document-name')
      if (!doc || doc.querySelector('input')) return
      const input = el('input', 'document-title-input')
      input.value = this.title
      input.setAttribute('aria-label', '笔记标题')
      doc.replaceChildren(input)
      input.onblur = () => {
        const title = input.value.trim() || this.title
        doc.textContent = title
        if (title !== this.title) {
          this.setTitle(title)
          this.post('titleChanged', { title })
        }
      }
      input.onkeydown = e => {
        if (e.isComposing || e.keyCode === 229) return
        if (e.key === 'Escape' || e.key === 'Enter') {
          e.preventDefault()
          if (e.key === 'Escape') input.value = this.title
          input.blur()
          if (e.key === 'Enter') this.focusEditor()
        }
      }
      input.focus()
      input.select()
    }

    focusEditor() {
      if (this.mode === 'markdown') this.rich.focus()
      else if (this.mode === 'map') this.map.view.focus({ preventScroll: true })
      else this.fields.focus({ id: this.active || this.tree.rows[0].id })
    }

    select(id) {
      if (this.active !== id) this.tree.group = null
      this.active = id
      if (this.mode === 'map') this.map.select(id)
    }

    breadcrumbs() {
      this.crumbs.hidden = !this.tree.root
      this.crumbs.replaceChildren()
      if (!this.tree.root) return
      const path = [{ id: '', title: this.title }, ...this.tree.path(this.tree.root)]
      const back = button('back', '返回上一级  ⌘[', 'left')
      this.crumbs.append(back)
      path.forEach((row, i) => {
        if (i) this.crumbs.append(icon('right'))
        const label = row.title || '无标题'
        const crumb = button('crumb', label)
        crumb.dataset.target = row.id
        crumb.textContent = label
        crumb.disabled = i === path.length - 1
        this.crumbs.append(crumb)
      })
    }

    taskButton(row) {
      const check = button('complete', row.task ? '取消完成' : '标记完成', row.task ? 'check' : null, 'task-check')
      check.setAttribute('role', 'checkbox')
      check.setAttribute('aria-checked', String(row.task))
      return check
    }

    render(fit = false) {
      this.fields.bar.hidden = true
      this.breadcrumbs()
      if (this.mode === 'map') { this.map.render(fit); return }
      const { tree } = this
      const topLevel = []
      if (!tree.root) {
        const title = this.page.querySelector('h1.document-name') || el('h1', 'document-name')
        if (title.textContent !== this.title && !title.querySelector('input')) title.textContent = this.title
        if (this.canRename) {
          title.title = '编辑标题'
          title.tabIndex = 0
          title.onclick = () => this.editTitle()
          title.onkeydown = e => { if (e.target === title && e.key === 'Enter') this.editTitle() }
        }
        topLevel.push(title)
      }
      const containers = [topLevel]
      const groups = new Map([[this.page, topLevel]])
      const next = new Map()
      const top = tree.get(tree.root)?.depth || 0
      let maxDepth = 0
      const indices = new Map(tree.rows.map((row, index) => [row.id, index]))
      for (const row of tree.visible()) {
        const depth = row.depth - top
        const focused = row.id === tree.root
        const folded = tree.folded.has(row.id)
        const hasChildren = tree.hasChildren(indices.get(row.id))
        const cached = this.branches.get(row.id)
        const entry = cached?.row === row && cached.focused === focused && cached.folded === folded &&
          cached.hasChildren === hasChildren ? cached : this.createBranch(row, focused, folded, hasChildren)
        next.set(row.id, entry)
        containers[depth].push(entry.branch)
        if (entry.children) {
          containers[depth + 1] = []
          groups.set(entry.children, containers[depth + 1])
        }
        maxDepth = Math.max(maxDepth, depth)
      }
      this.branches = next
      this.page.style.setProperty('--levels', Math.max(1, maxDepth))
      topLevel.push(this.page.querySelector('.append-topic') || button('append', '添加主题', 'plus', 'append-topic'))
      for (const [parent, children] of groups) reconcile(parent, children)
    }

    createBranch(row, focused, folded, hasChildren) {
      const branch = el('div', 'topic-branch' + (focused ? ' focused-root' : ''))
      const line = el('div', 'topic-line')
      line.dataset.topic = row.id
      line.dataset.heading = row.heading
      line.classList.toggle('done', row.task === true)
      const gutter = el('div', 'gutter')
      const more = button('context', '主题操作', 'more', 'topic-options')
      gutter.append(more)
      if (hasChildren) {
        const fold = button('fold', folded ? '展开  ⌘.' : '折叠  ⌘.', folded ? 'right' : 'down', 'topic-fold')
        fold.setAttribute('aria-expanded', String(!folded))
        gutter.append(fold)
      }
      const dot = button('focus', focused ? '返回上一级' : '聚焦主题  ⌘]', null, 'dot')
      dot.classList.toggle('folded', hasChildren && folded)
      gutter.append(dot)
      line.append(gutter)
      if (row.task != null) line.append(this.taskButton(row))
      const text = el('div', 'topic-text')
      text.append(this.fields.create(row, 'title'))
      if (row.note) text.append(this.fields.create(row, 'note'))
      line.append(text)
      branch.append(line)
      const children = hasChildren && !folded ? el('div', 'topic-children') : null
      if (children) branch.append(children)
      return { row, focused, folded, hasChildren, branch, children }
    }

    edit(field = 'title', selectAll = false) {
      if (!this.active) return
      if (this.mode === 'map') {
        if (this.map.world.querySelector('.editing')) this.map.render()
        this.map.prepareEdit(this.active)
        const node = this.map.nodes.get(this.active)
        node?.classList.add('editing')
        if (field === 'note') node?.querySelector('.map-description')?.remove()
      }
      this.fields.focus({ id: this.active, field })
      if (selectAll) this.fields.input?.select()
    }

    finishMapEdit() {
      if (this.mode === 'map' && this.map.world.querySelector('.editing')) {
        this.tree.group = null
        this.map.render()
        this.map.view.focus({ preventScroll: true })
      }
    }

    restore(position, edit = false) {
      if (!this.tree.get(position?.id)) return
      this.select(position.id)
      if (this.mode === 'map' && !edit) {
        this.map.view.focus({ preventScroll: true })
        this.map.ensureVisible(position.id)
      } else {
        if (this.mode === 'map') this.edit(position.field)
        this.fields.focus(position)
      }
    }

    changed() {
      this.dirty = true
      if (!this.composing) this.notify(this.markdown())
    }

    acceptInput(input, value, event, beforePaste = null) {
      const pos = this.fields.selection(input)
      const row = this.tree.get(pos.id)
      if (!row) return
      if (pos.field === 'title' && event?.inputType === 'insertText' && event.data === ' ' &&
          !this.composing && !event.isComposing && /^(?:#{1,3}|\[[ xX]\]) $/.test(value)) {
        const style = value[0] === '#' ? { heading: value.length - 1 } : { task: value[1] !== ' ' }
        this.modify(() => this.tree.update(pos.id, { ...style, title: '' }), { edit: true })
        return
      }
      const start = Math.max(0, pos.start + row[pos.field].length - value.length)
      const changed = this.tree.change(() => this.tree.update(pos.id, { [pos.field]: value }),
        beforePaste || { ...pos, start, end: start }, beforePaste ? null : pos.id + pos.field)
      if (changed) {
        this.branches.delete(pos.id)
        this.changed()
      }
    }

    modify(action, { position, edit = false, before } = {}) {
      const selection = before || this.fields.selection()
      const result = this.tree.change(action, selection)
      if (!result) return false
      const target = position || (typeof result === 'string' ? { id: result } : result === true ? selection : result)
      this.tree.reveal(target.id)
      this.active = target.id
      this.changed()
      this.render()
      this.restore(target, edit)
      return true
    }

    undo(redo) {
      const position = this.tree.undo(this.fields.selection(), redo)
      if (!position) return
      this.active = position.id
      this.changed()
      this.render()
      this.restore(position)
    }

    focus(id) {
      const from = this.tree.root
      this.tree.focus(id)
      this.active = id || from || this.tree.rows[0].id
      this.render(true)
      if (this.mode === 'outline') {
        this.outline.scrollTop = 0
        this.restore({ id: this.active })
      } else this.map.view.focus({ preventScroll: true })
    }

    heading(level) {
      if (this.mode === 'markdown') { this.rich.heading(level); return }
      const row = this.tree.get(this.active)
      if (row) this.modify(() => this.tree.update(row.id, { heading: level === 4 || row.heading === level ? 0 : level }))
    }

    insertImage(url) {
      if (this.mode === 'markdown') { this.rich.image(url); return }
      const row = this.tree.get(this.pendingImage || this.active)
      this.pendingImage = null
      if (!row || !/^data:image\/(?:png|jpeg|webp|gif);base64,[a-z0-9+/=]+$/i.test(url)) return
      const note = [row.note, '![图片](' + url + ')'].filter(Boolean).join('\n\n')
      this.modify(() => this.tree.update(row.id, { note }), { position: { id: row.id } })
    }

    command(cmd) { this.actions.execute(cmd) }
  }

  PaperOutline.NoteWorkspace = NoteWorkspace
})()
