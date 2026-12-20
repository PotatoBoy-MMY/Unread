// 指针移动超过阈值才拖动，单击圆点仍然进入主题。两种视图共享同一套落点规则。
(() => {
  'use strict'
  class TopicDrag {
    constructor(app) {
      this.app = app
      document.addEventListener('pointerdown', e => {
        if (e.button || e.target.closest('textarea,input,a,button:not(.dot)')) return
        const handle = e.target.closest('.dot,.map-node')
        if (!handle) return
        const node = handle.closest('[data-topic]')
        const id = node.dataset.topic
        if (!id || id === app.tree.root) return
        this.press = { node, id, pointer: e.pointerId, x: e.clientX, y: e.clientY }
      })
      document.addEventListener('pointermove', e => this.move(e))
      document.addEventListener('pointercancel', () => this.cancel())
      window.addEventListener('blur', () => this.cancel())
      document.addEventListener('pointerup', e => {
        if (!this.press || e.pointerId !== this.press.pointer) return
        const { id } = this.press
        const target = this.target?.dataset.topic || null, where = this.target?.dataset.drop
        if (!this.cancel()) return
        e.preventDefault()
        if (where) {
          app.modify(() => app.tree.move(id, target, where), { before: { id }, position: { id } })
        }
      })
      document.addEventListener('click', e => {
        if (!this.skipClick) return
        e.stopImmediatePropagation()
        e.preventDefault()
        this.skipClick = false
      }, true)
    }

    move(e) {
      const { app, press } = this
      if (!press || e.pointerId !== press.pointer) return
      if (!press.node.isConnected) { this.cancel(); return }
      if (!this.ghost) {
        if (Math.hypot(e.clientX - press.x, e.clientY - press.y) < 5) return
        if (e.isTrusted) press.node.setPointerCapture(press.pointer)
        this.ghost = PaperOutline.el('div', 'topic-ghost floating', app.tree.get(press.id).title || '主题')
        document.body.append(this.ghost)
        press.node.classList.add('moving')
        app.actions.close()
        app.fields.bar.hidden = true
        const start = app.tree.index(press.id)
        this.branch = new Set(app.tree.rows.slice(start, app.tree.end(start)).map(r => r.id))
        this.tick()
      }
      e.preventDefault()
      this.x = e.clientX
      this.y = e.clientY
      this.ghost.style.transform = 'translate(' + (this.x + 12) + 'px,' + (this.y + 12) + 'px)'
      this.indicate()
    }

    indicate() {
      if (this.target) delete this.target.dataset.drop
      this.target = null
      const node = document.elementFromPoint(this.x, this.y)?.closest('[data-topic],#outlinePage .document-name')
      if (!node || this.branch.has(node.dataset.topic)) return
      const rect = node.getBoundingClientRect()
      const horizontal = this.app.mode === 'map' && this.app.map.controls.layout === 'down'
      const fraction = horizontal ? (this.x - rect.left) / rect.width : (this.y - rect.top) / rect.height
      const center = !node.dataset.topic || node.dataset.topic === this.app.tree.root
      node.dataset.drop = center ? 'child' : fraction < .28 ? 'before' : fraction > .72 ? 'after' : 'child'
      this.target = node
    }

    tick() {
      this.frame = requestAnimationFrame(() => {
        if (!this.ghost) return
        const isMap = this.app.mode === 'map'
        const view = isMap ? this.app.map.view : this.app.outline
        const rect = view.getBoundingClientRect()
        const dy = this.y < rect.top + 24 ? -7 : this.y > rect.bottom - 24 ? 7 : 0
        const dx = this.x < rect.left + 24 ? -7 : this.x > rect.right - 24 ? 7 : 0
        if (dx || dy) {
          if (isMap) this.app.map.pan(this.app.map.x - dx, this.app.map.y - dy)
          else view.scrollBy(dx, dy)
          this.indicate()
        }
        this.tick()
      })
    }

    cancel() {
      this.press?.node.classList.remove('moving')
      this.press = null
      if (!this.ghost) return false
      cancelAnimationFrame(this.frame)
      this.ghost.remove()
      this.ghost = null
      if (this.target) delete this.target.dataset.drop
      this.target = null
      this.skipClick = true
      setTimeout(() => { this.skipClick = false }, 0)
      return true
    }
  }
  PaperOutline.TopicDrag = TopicDrag
})()
