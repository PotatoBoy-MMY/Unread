// 大纲和导图共用先序序列。每次操作替换行，撤销只保存引用，不拷贝图片和长备注。
(() => {
  'use strict'

  function topic(depth = 0, title = '') {
    return { id: crypto.randomUUID(), depth, title, note: '', task: null, heading: 0 }
  }

  class OutlineTree {
    constructor(rows = []) {
      this.rows = rows.length ? rows : [topic()]
      this.folded = new Set()
      this.root = null
      this.past = []
      this.future = []
      this.group = null
    }

    index(id) { return this.rows.findIndex(row => row.id === id) }
    get(id) { return this.rows.find(row => row.id === id) }

    // 主题及其全部后代占据 [index, end)。
    end(index) {
      let end = index + 1
      while (end < this.rows.length && this.rows[end].depth > this.rows[index].depth) end++
      return end
    }

    hasChildren(index) {
      return index >= 0 && this.rows[index + 1]?.depth > this.rows[index].depth
    }

    parent(index) {
      const depth = this.rows[index]?.depth
      if (!depth) return -1
      while (--index >= 0 && this.rows[index].depth >= depth) {}
      return index
    }

    path(id) {
      const result = []
      for (let i = this.index(id); i >= 0; i = this.parent(i)) result.push(this.rows[i])
      return result.reverse()
    }

    visible() {
      const root = this.index(this.root)
      const limit = root < 0 ? this.rows.length : this.end(root)
      const visible = []
      for (let i = Math.max(0, root); i < limit;) {
        visible.push(this.rows[i])
        i = this.folded.has(this.rows[i].id) ? this.end(i) : i + 1
      }
      return visible
    }

    reveal(id) {
      const path = this.path(id)
      if (!path.some(row => row.id === this.root)) this.root = null
      for (const row of path.slice(0, -1)) this.folded.delete(row.id)
    }

    focus(id) {
      this.group = null
      this.root = this.get(id)?.id ?? null
      this.folded.delete(this.root)
    }

    // 只记录正文变更。浏览、缩放、聚焦、折叠不参与撤销，也不触发保存。
    change(action, selection, group = null) {
      const before = this.rows
      const result = action()
      if (before === this.rows) return false
      const now = Date.now()
      if (!group || this.group !== group || now - this.lastEdit > 750) {
        this.past.push({ rows: before, selection })
        if (this.past.length > 100) this.past.shift()
      }
      this.future.length = 0
      this.group = group
      this.lastEdit = now
      if (this.root && !this.get(this.root)) this.root = null
      return result || true
    }

    undo(selection, redo = false) {
      const entry = (redo ? this.future : this.past).pop()
      if (!entry) return null
      ;(redo ? this.past : this.future).push({ rows: this.rows, selection })
      this.rows = entry.rows
      this.group = null
      this.reveal(entry.selection?.id)
      return entry.selection || { id: this.rows[0].id }
    }

    update(id, values) {
      const index = this.index(id)
      const row = this.rows[index]
      if (!row || Object.keys(values).every(key => row[key] === values[key])) return
      this.rows = this.rows.slice()
      this.rows[index] = { ...row, ...values }
    }

    insert(index, rows) {
      this.rows = this.rows.slice(0, index).concat(rows, this.rows.slice(index))
      return rows[0].id
    }

    add(id, where = 'after', title = '') {
      const i = this.index(id)
      if (i < 0) return this.insert(this.rows.length, [topic(0, title)])
      const row = this.rows[i]
      if (where === 'child' || where === 'firstChild' || id === this.root) {
        this.folded.delete(id)
        return this.insert(where === 'firstChild' ? i + 1 : this.end(i), [topic(row.depth + 1, title)])
      }
      const next = topic(row.depth, title)
      if (row.task !== null) next.task = false
      return this.insert(where === 'before' ? i : this.end(i), [next])
    }

    split(id, start, end = start) {
      const i = this.index(id)
      const row = this.rows[i]
      if (!row) return
      if (start === 0 && end === 0 && row.title && id !== this.root) {
        return this.add(id, 'before')
      }
      this.update(id, { title: row.title.slice(0, start) })
      const child = id === this.root || (this.hasChildren(i) && !this.folded.has(id))
      return this.add(id, child ? 'firstChild' : 'after', row.title.slice(end))
    }

    duplicate(id) {
      const i = this.index(id)
      if (i < 0 || id === this.root) return
      const end = this.end(i)
      const copy = this.rows.slice(i, end).map(row => ({ ...row, id: crypto.randomUUID() }))
      return this.insert(end, copy)
    }

    remove(id) {
      const i = this.index(id)
      if (i < 0) return
      const end = this.end(i)
      const nearby = this.visible()
      const prev = nearby[nearby.findIndex(row => row.id === id) - 1]
      const parent = this.rows[this.parent(i)]
      this.rows = this.rows.slice(0, i).concat(this.rows.slice(end))
      if (id === this.root) this.focus(parent?.id)
      if (!this.rows.length) this.rows = [topic()]
      return (prev || parent || this.rows[i] || this.rows[0]).id
    }

    // 行首退格合并时保留备注和所有后代，绝不隐式删掉折叠的子树。
    merge(id) {
      const i = this.index(id)
      if (i <= 0 || id === this.root) return
      const row = this.rows[i]
      const visible = this.visible()
      const prev = visible[visible.findIndex(item => item.id === id) - 1]
      if (!prev) return
      const end = this.end(i)
      const delta = prev.depth - row.depth
      const children = this.rows.slice(i + 1, end).map(child => ({ ...child, depth: child.depth + delta }))
      this.rows = this.rows.slice(0, i).concat(children, this.rows.slice(end))
      this.update(prev.id, {
        title: prev.title + row.title,
        note: [prev.note, row.note].filter(Boolean).join('\n'),
        task: prev.task ?? row.task
      })
      this.folded.delete(prev.id)
      return { id: prev.id, start: prev.title.length }
    }

    move(id, targetID, placement) {
      if (!targetID && !this.root && placement === 'child') {
        // 放到导图中心或文档标题时提升为最后一个顶层主题。
        let last = this.rows.length - 1
        while (last > 0 && this.rows[last].depth) last--
        return this.move(id, this.rows[last].id, 'after')
      }
      const i = this.index(id), target = this.index(targetID)
      if (i < 0 || target < 0 || id === this.root) return
      const end = this.end(i)
      if (target >= i && target < end) return
      const root = this.index(this.root)
      if (root >= 0 && (target < root || target >= this.end(root) ||
          (target === root && placement !== 'child'))) return
      const delta = this.rows[target].depth + (placement === 'child' ? 1 : 0) - this.rows[i].depth
      let at = placement === 'before' ? target : this.end(target)
      if (at >= end) at -= end - i
      if (at === i && !delta) return
      const branch = this.rows.slice(i, end).map(row => delta ? { ...row, depth: row.depth + delta } : row)
      this.rows = this.rows.slice(0, i).concat(this.rows.slice(end))
      if (placement === 'child') this.folded.delete(targetID)
      return this.insert(at, branch)
    }

    reposition(id, direction) {
      const i = this.index(id)
      if (i < 0 || id === this.root) return
      const row = this.rows[i]
      if (direction === 'outdent') {
        const parent = this.rows[this.parent(i)]
        if (parent) return this.move(id, parent.id, 'after')
      } else if (direction === 'down') {
        const next = this.rows[this.end(i)]
        if (next?.depth === row.depth) return this.move(id, next.id, 'after')
      } else {
        let p = i - 1
        while (p >= 0 && this.rows[p].depth > row.depth) p--
        if (this.rows[p]?.depth === row.depth) {
          return this.move(id, this.rows[p].id, direction === 'indent' ? 'child' : 'before')
        }
      }
    }
  }

  globalThis.PaperOutline = { topic, OutlineTree }
})()
