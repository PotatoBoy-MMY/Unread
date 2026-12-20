// 导图使用同一组主题和编辑命令。由实际文本尺寸布局，SVG 只绘制连线。
(() => {
  'use strict'
  const { el, button } = PaperOutline
  const clamp = (value, low, high) => Math.max(low, Math.min(value, high))

  class MindMap {
    constructor(app) {
      this.app = app
      this.view = document.getElementById('mapView')
      this.world = document.getElementById('mapWorld')
      this.scale = 1
      this.x = this.y = 0
      this.controls = new PaperOutline.MapControls(this)
      this.nodes = new Map()
      this.hasSelection = false
      this.camera = 'auto'
      this.view.addEventListener('wheel', e => {
        if (e.target.closest('.map-options,.map-node.editing .topic-field')) return
        e.preventDefault()
        if (e.ctrlKey || e.metaKey) {
          const rect = this.view.getBoundingClientRect()
          this.zoom(this.scale * Math.exp(-e.deltaY * .01), e.clientX - rect.x, e.clientY - rect.y)
        } else this.pan(this.x - e.deltaX, this.y - e.deltaY)
      }, { passive: false })
      this.view.addEventListener('gesturestart', e => {
        e.preventDefault()
        this.pinchStart = this.scale
      })
      this.view.addEventListener('gesturechange', e => {
        e.preventDefault()
        this.zoom(this.pinchStart * e.scale)
      })
      this.view.addEventListener('pointerdown', e => {
        if (e.button || e.target.closest('[data-topic],button,.map-tools,.map-options')) return
        e.preventDefault()
        this.app.finishMapEdit()
        this.clearSelection()
        this.view.focus({ preventScroll: true })
        if (e.isTrusted) this.view.setPointerCapture(e.pointerId)
        this.view.classList.add('panning')
        const x = this.x - e.clientX, y = this.y - e.clientY
        this.view.onpointermove = event => this.pan(x + event.clientX, y + event.clientY)
        this.view.onpointerup = this.view.onpointercancel = this.view.onlostpointercapture = () => {
          this.view.onpointermove = null
          this.view.classList.remove('panning')
        }
      })
      this.view.addEventListener('dblclick', e => {
        if (e.target.closest('textarea,input,button,a')) return
        const node = e.target.closest('[data-topic]')
        if (!node) return
        this.app.select(node.dataset.topic || null)
        if (node.dataset.topic) this.app.edit(e.target.closest('.map-description') ? 'note' : 'title', true)
        else if (this.app.canRename) {
          this.prepareEdit(null)
          this.app.editTitle()
          this.relayout(null)
        }
      })
      this.resize = new ResizeObserver(entries => {
        if (this.view.hidden || !this.canvas?.isConnected) return
        // SwiftUI 初次挂载以及隐藏的笔记栏可能还没有尺寸，等到实际可见后再布局。
        if (!this.geometry) { this.relayout(undefined, true); return }
        const resizing = entries.some(entry => entry.target === this.view)
        const changed = entries.some(({ target }) => {
          const box = this.geometry.nodes.get(target.dataset.topic || null)
          return target !== this.view && box && (target.offsetWidth !== box.width || target.offsetHeight !== box.height)
        })
        if (resizing || changed) {
          this.relayout(this.hasSelection ? this.app.active : undefined, resizing && this.camera === 'auto')
          if (resizing && this.camera === 'manual') this.pan(this.x, this.y)
        }
      })
      this.resize.observe(this.view)
    }

    render(reset = false) {
      const { app, world } = this
      const { tree } = app
      const root = tree.get(tree.root)
      const rootDepth = root?.depth ?? -1
      const fresh = tree !== this.currentTree || tree.root !== this.root
      if (fresh) {
        this.currentTree = tree
        this.root = tree.root
        this.hasSelection = false
        this.geometry = null
      }
      this.indices = new Map(tree.rows.map((row, index) => [row.id, index]))
      for (const node of this.nodes.values()) this.resize.unobserve(node)
      this.nodes.clear()
      this.canvas = document.createElementNS('http://www.w3.org/2000/svg', 'svg')
      this.canvas.classList.add('connectors')
      this.canvas.setAttribute('aria-hidden', 'true')
      const fragment = document.createDocumentFragment()
      fragment.append(this.canvas, this.node(root, 0))
      for (const row of tree.visible()) {
        if (row.id !== tree.root) fragment.append(this.node(row, row.depth - rootDepth))
      }
      world.replaceChildren(fragment)
      this.relayout(reset ? undefined : app.active, fresh)
    }

    node(row, level) {
      const { app } = this
      const center = level === 0
      const id = row?.id ?? null
      const node = el('div', 'map-node' + (center ? ' center' : ''))
      this.nodes.set(id, node)
      node.dataset.topic = id || ''
      node.dataset.level = level
      this.resize.observe(node)
      node.classList.toggle('selected', this.hasSelection && id === app.active)
      node.setAttribute('role', 'group')
      node.setAttribute('aria-label', row ? row.title || '主题' : app.title)
      const text = el('div', 'topic-text')
      if (row) {
        if (row.task != null) node.append(app.taskButton(row))
        node.classList.toggle('done', row.task === true)
        text.append(app.fields.create(row, 'title', true))
        if (row.note) {
          const note = el('div', 'map-description rendered')
          const sample = row.note.replace(/!\[([^\]]*)\]\([^)]+\)/g, (_, alt) => alt || '图片')
            .replace(/^>\s?/gm, '').trim().slice(0, 512)
          note.innerHTML = renderMarkdownPreview(sample)
          text.append(note)
        }
      } else text.append(el('div', 'document-name', app.title))
      node.append(text)
      const i = this.indices.get(id)
      if (row && app.tree.hasChildren(i)) {
        const folded = app.tree.folded.has(id)
        const count = folded ? app.tree.end(i) - i - 1 : 0
        node.classList.add(folded ? 'folded' : 'expanded')
        const fold = button('fold', folded ? '展开 ' + count + ' 个子主题' : '折叠  ⌘.', folded ? null : 'minus', 'map-fold')
        if (folded) fold.textContent = count
        fold.setAttribute('aria-expanded', String(!folded))
        node.append(fold)
      }
      node.append(button('child', '添加子主题  Tab', 'plus', 'map-add'))
      return node
    }

    select(id) {
      this.hasSelection = true
      this.world.querySelector('.selected')?.classList.remove('selected')
      this.nodes.get(id)?.classList.add('selected')
    }

    clearSelection() {
      this.hasSelection = false
      this.world.querySelector('.selected')?.classList.remove('selected')
    }

    // 先读取真实尺寸，再统一写入位置和连线，避免嵌套容器的累计缩进。
    relayout(id, reset = false) {
      const { view, world, canvas, nodes } = this
      if (!view.clientWidth || !view.clientHeight || view.hidden || !canvas?.isConnected) return
      const previous = this.geometry
      const data = Array.from(nodes, ([id, element]) => ({
        id, level: Number(element.dataset.level), width: element.offsetWidth, height: element.offsetHeight
      }))
      const geometry = PaperOutline.layoutMap(data, this.controls.layout, view.clientWidth)
      this.geometry = geometry
      world.style.width = geometry.width + 'px'
      world.style.height = geometry.height + 'px'
      for (const [key, box] of geometry.nodes) {
        const node = nodes.get(key)
        node.style.left = (box.x - box.width / 2) + 'px'
        node.style.top = (box.y - box.height / 2) + 'px'
        node.dataset.side = box.side
        if (box.branch != null) node.dataset.color = box.branch % 6
      }
      canvas.replaceChildren(...geometry.paths.map(({ d, branch }) => {
        const path = document.createElementNS(canvas.namespaceURI, 'path')
        path.setAttribute('d', d)
        if (branch != null) path.dataset.color = branch % 6
        return path
      }))

      if (reset || !previous) this.fit(false)
      else if (this.camera === 'fit' && id === undefined) this.fit()
      else {
        if (id !== undefined) this.camera = 'manual'
        // 折叠、输入和新增节点时，以操作中的主题（或新主题的父级）为锚点。
        let anchor = geometry.nodes.has(id) ? id : this.root
        if (!previous.nodes.has(anchor)) anchor = geometry.nodes.get(anchor)?.parent
        const from = previous.nodes.get(anchor), to = geometry.nodes.get(anchor)
        if (from && to) {
          this.x += (from.x - to.x) * this.scale
          this.y += (from.y - to.y) * this.scale
          this.transform()
        }
      }
      if (id !== undefined) this.ensureVisible(id)
    }

    transform() {
      this.world.style.transform = 'translate(' + this.x + 'px,' + this.y + 'px) scale(' + this.scale + ')'
      this.controls.updateScale(this.scale)
    }

    area() {
      const { clientWidth: w, clientHeight: h } = this.view
      const bar = this.controls.tools.getBoundingClientRect()
      return bar.width > bar.height
        ? { w, h: Math.max(40, h - bar.height - 16) }
        : { w: Math.max(60, w - bar.width - 16), h }
    }

    fit(explicit = true) {
      if (!this.geometry) return
      const { w, h } = this.area()
      const { width, height } = this.geometry
      const ratio = Math.min(1, (w - 34) / width, (h - 34) / height)
      this.camera = explicit ? 'fit' : 'auto'
      this.scale = explicit ? ratio : Math.max(w < 520 ? .90 : .78, ratio)
      this.x = (w - width * this.scale) / 2
      this.y = (h - height * this.scale) / 2
      const root = this.geometry.nodes.get(this.root)
      if (!explicit && root) {
        // 大图默认保留可读字号并露出根主题；只有主动选择“适合窗口”才缩到全景。
        for (const [axis, size, extent] of [['x', 'width', w], ['y', 'height', h]]) {
          if (this.geometry[size] * this.scale <= extent) continue
          this[axis] = clamp(extent / 2 - root[axis] * this.scale, extent - this.geometry[size] * this.scale - 16, 16)
        }
      }
      this.transform()
    }

    centerRoot() {
      if (!this.geometry) return
      const root = this.geometry.nodes.get(this.root)
      const { w, h } = this.area()
      this.pan(w / 2 - root.x * this.scale, h / 2 - root.y * this.scale)
    }

    zoom(value, cx, cy) {
      if (!this.geometry) return
      const { w, h } = this.area()
      cx ??= w / 2
      cy ??= h / 2
      const next = clamp(value, Math.min(this.scale, .05), 2.5)
      const ratio = next / this.scale
      this.scale = next
      this.pan(cx - (cx - this.x) * ratio, cy - (cy - this.y) * ratio)
    }

    pan(x, y) {
      if (!this.geometry) return
      this.camera = 'manual'
      const { w, h } = this.area()
      this.x = clamp(x, 26 - this.geometry.width * this.scale, w - 26)
      this.y = clamp(y, 26 - this.geometry.height * this.scale, h - 26)
      this.transform()
    }

    prepareEdit(id) {
      const box = this.geometry?.nodes.get(id)
      if (!box) return
      this.select(id)
      if (this.scale < .85) this.zoom(1, this.x + box.x * this.scale, this.y + box.y * this.scale)
      this.camera = 'manual'
    }

    ensureVisible(id) {
      const box = this.geometry?.nodes.get(id)
      if (!box) return
      const { w, h } = this.area()
      const shift = (pos, length, limit) => {
        const margin = Math.min(limit / 2, length * this.scale / 2 + 23)
        return clamp(pos, margin, limit - margin) - pos
      }
      const dx = shift(this.x + box.x * this.scale, box.width, w)
      const dy = shift(this.y + box.y * this.scale, box.height, h)
      if (dx || dy) this.pan(this.x + dx, this.y + dy)
    }

    navigate(key) {
      if (!this.geometry) return
      const { nodes } = this.geometry
      const active = nodes.get(this.hasSelection ? this.app.active : this.root)
      if (!active) return
      const down = this.controls.layout === 'down'
      const along = down ? key === 'ArrowDown' || key === 'ArrowUp' : key === 'ArrowLeft' || key === 'ArrowRight'
      const forward = key === 'ArrowRight' || key === 'ArrowDown'
      const parent = nodes.get(active.parent)
      let next
      if (along) {
        // 横向沿父子连线，纵向在同级间移动。组织结构图旋转两个方向。
        if (parent && (active.side !== 'left') !== forward) next = parent
        else {
          const children = active.children.filter(child => (child.side !== 'left') === forward)
          next = children.reduce((best, child) =>
            !best || Math.abs(child.v - active.v) < Math.abs(best.v - active.v) ? child : best, null)
        }
      } else if (parent) {
        const peers = parent.children.filter(child => child.side === active.side)
        next = peers[peers.indexOf(active) + (forward ? 1 : -1)]
      }
      if (next) {
        this.app.select(next.id)
        this.ensureVisible(next.id)
      }
    }
  }

  PaperOutline.MindMap = MindMap
})()
