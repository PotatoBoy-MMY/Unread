(() => {
  'use strict'
  const { el, icon } = PaperOutline
  const layouts = { logic: '逻辑图', balanced: '双侧导图', left: '向左展开', down: '组织结构图' }
  const palettes = { auto: '跟随阅读器', white: '纯白', color: '彩色分支', paper: '暖纸', night: '夜蓝' }

  // 结构按钮的图标同时展示分支方向和连接方式。
  function diagram(layout) {
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg')
    svg.setAttribute('viewBox', '0 0 72 42')
    svg.setAttribute('aria-hidden', 'true')
    const part = (name, attrs) => {
      const node = document.createElementNS(svg.namespaceURI, name)
      for (const [attr, value] of Object.entries(attrs)) node.setAttribute(attr, value)
      svg.append(node)
    }
    const box = (x, y, width = 14, height = 8) => part('rect', {
      x, y, width, height, rx: 1.7, fill: 'currentColor', opacity: width === 14 ? .55 : 1
    })
    const lines = d => part('path', { d, stroke: 'currentColor', 'stroke-width': 2, fill: 'none' })
    if (layout === 'down') {
      lines('M36 12V30M12 30V21H60V30')
      box(25, 2, 22, 11)
      for (const x of [5, 29, 53]) box(x, 30)
    } else if (layout === 'balanced') {
      lines('M14 7H18Q22 7 22 11V31Q22 35 18 35H14M22 21H50M58 7H54Q50 7 50 11V31Q50 35 54 35H58')
      box(27, 14, 18, 14)
      for (const x of [0, 58]) for (const y of [3, 31]) box(x, y)
    } else {
      if (layout === 'left') svg.style.transform = 'scaleX(-1)'
      lines('M25 21H52M52 7H39V35H52')
      box(5, 14, 22, 14)
      for (const y of [3, 17, 31]) box(52, y)
    }
    return svg
  }

  class MapControls {
    constructor(map) {
      this.map = map
      this.tools = map.view.querySelector('.map-tools')
      this.panel = document.getElementById('mapOptions')
      this.scale = document.getElementById('mapScale')
      this.slider = document.getElementById('mapZoom')
      this.slider.oninput = () => map.zoom(Number(this.slider.value) / 100)
      this.build('layout', layouts)
      this.build('palette', palettes)
      this.load({})
      for (const button of this.tools.querySelectorAll('[data-panel]')) {
        button.onclick = () => this.toggle(button)
      }
      document.addEventListener('pointerdown', e => {
        if (!e.target.closest('.map-tools,.map-options')) this.close()
      })
      for (const region of [this.panel, this.tools]) {
        region.addEventListener('mousedown', e => { if (e.target.closest('button')) e.preventDefault() })
        region.addEventListener('keydown', e => {
          if (e.key === 'Escape') { this.close(); map.view.focus({ preventScroll: true }) }
          if (!e.metaKey && !e.ctrlKey) e.stopPropagation()
        })
      }
    }

    build(key, choices) {
      const group = this.panel.querySelector('[data-options="' + key + '"]')
      for (const [value, label] of Object.entries(choices)) {
        const item = el('button')
        item.dataset[key] = value
        if (key === 'layout') item.append(diagram(value))
        else {
          const swatch = el('span', 'swatch')
          for (let i = 0; i < 3; i++) swatch.append(el('i'))
          item.append(swatch)
        }
        item.append(el('span', '', label))
        if (key === 'palette') item.append(icon('check'))
        item.onclick = () => this.choose(key, value)
        group.append(item)
      }
    }

    load({ mapLayout, mapPalette }) {
      this.layout = Object.hasOwn(layouts, mapLayout) ? mapLayout : 'logic'
      this.palette = Object.hasOwn(palettes, mapPalette) ? mapPalette : 'auto'
      this.sync()
    }

    sync() {
      this.map.view.dataset.layout = this.layout
      this.map.view.dataset.palette = this.palette
      const button = document.getElementById('mapLayout')
      button.replaceChildren(diagram(this.layout))
      button.title = '结构 · ' + layouts[this.layout]
      document.getElementById('mapPalette').title = '配色 · ' + palettes[this.palette]
      for (const option of this.panel.querySelectorAll('button[data-layout],button[data-palette]')) {
        const selected = option.dataset.layout === this.layout || option.dataset.palette === this.palette
        option.setAttribute('aria-pressed', String(selected))
      }
    }

    choose(key, value) {
      this.close()
      if (this[key] === value) return
      this[key] = value
      this.sync()
      if (key === 'layout') {
        const editing = this.map.world.querySelector('.editing,.document-title-input')
        this.map.relayout(editing ? this.map.app.active : undefined, true)
      }
      this.map.app.post('mapAppearanceChanged', { layout: this.layout, palette: this.palette })
    }

    toggle(button) {
      const wasOpen = button.getAttribute('aria-expanded') === 'true'
      this.close()
      if (wasOpen) return
      this.map.app.actions.close()
      this.map.app.fields.bar.hidden = true
      button.setAttribute('aria-expanded', 'true')
      for (const group of this.panel.children) group.hidden = group.dataset.options !== button.dataset.panel
      this.panel.hidden = false
    }

    close() {
      if (this.panel.hidden) return false
      this.panel.hidden = true
      this.tools.querySelector('[aria-expanded="true"]')?.setAttribute('aria-expanded', 'false')
      return true
    }

    updateScale(ratio) {
      const value = Math.round(ratio * 100)
      this.scale.textContent = value ? value + '%' : '<1%'
      this.slider.value = value
    }
  }
  PaperOutline.MapControls = MapControls
})()
