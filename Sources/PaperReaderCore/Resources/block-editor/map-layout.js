// 可见主题按先序排列。沿分支方向逐级推进，垂直于分支的方向按子树实际占用的宽度或高度排布。
(() => {
  'use strict'

  function span(group, gap) {
    return group.reduce((sum, node) => sum + node.span, 0) + Math.max(0, group.length - 1) * gap
  }

  // 奇数个孩子时，父主题与中间一个对齐；偶数时取中间两个主题的中点。
  function middle(group, gap) {
    const mid = Math.floor(group.length / 2)
    let start = 0
    for (let i = 0; i < mid; i++) start += group[i].span + gap
    if (group.length % 2) return start + group[mid].pivot
    const prev = group[mid - 1]
    return start + (group[mid].pivot + prev.pivot - prev.span - gap) / 2
  }

  // 保持大纲顺序，找出左右两侧总高度最接近的分割点。折叠的后代不占空间。
  function splitBranches(children, gap) {
    if (children.length < 2) return children.length
    const total = span(children, gap) + gap
    let best = 1, distance = Infinity, height = 0
    for (let i = 0; i < children.length - 1; i++) {
      height += children[i].span + gap
      const diff = Math.abs(total - height * 2)
      if (diff <= distance) { best = i + 1; distance = diff }
    }
    return best
  }

  function layoutMap(items, layout, viewportWidth) {
    const compact = viewportWidth < 520
    const narrow = viewportWidth < 320
    const down = layout === 'down'
    const balanced = layout === 'balanced'
    const nodes = new Map(), stack = []
    for (const item of items) {
      const { level, width, height } = item
      const parent = stack[level - 1]
      const node = {
        ...item, children: [], parent: parent?.id,
        length: down ? height : width, span: down ? width : height, pivot: (down ? width : height) / 2,
        peerGap: level === 0 ? (compact ? 16 : 22) : (compact ? 9 : 12),
        step: level === 0 ? (narrow ? 28 : compact ? 38 : 76) : (narrow ? 24 : compact ? 30 : 46),
        branch: level === 1 ? parent.children.length : parent?.branch
      }
      if (parent) parent.children.push(node)
      nodes.set(node.id, node)
      stack[level] = node
    }
    const order = [...nodes.values()]
    const root = order[0]
    for (let i = order.length - 1; i > 0; i--) {
      const node = order[i]
      if (!node.children.length) continue
      const extent = span(node.children, node.peerGap)
      const center = middle(node.children, node.peerGap)
      const half = node.span / 2
      node.pivot = Math.max(half, center)
      node.span = node.pivot + Math.max(half, extent - center)
    }
    root.u = root.v = 0
    root.side = down ? 'down' : layout === 'left' ? 'left' : 'right'
    const split = balanced ? splitBranches(root.children, root.peerGap) : root.children.length
    const groups = []
    let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity

    function place(parent, children, side) {
      if (!children.length) return
      const sign = side === 'left' ? -1 : 1
      let center = middle(children, parent.peerGap)
      // 根主题对准主干两端的中点，避免头尾子树高度差把整张图的重心拉偏。
      if (parent === root) {
        const last = children.at(-1)
        center = (children[0].pivot + span(children, parent.peerGap) - last.span + last.pivot) / 2
      }
      let cursor = parent.v - center
      const start = parent.u + sign * parent.length / 2
      for (const child of children) {
        child.side = side
        child.u = start + sign * (parent.step + child.length / 2)
        child.v = cursor + child.pivot
        cursor += child.span + parent.peerGap
      }
      groups.push({ parent, children, sign })
    }

    for (const node of order) {
      if (node === root && balanced) {
        place(root, root.children.slice(0, split), 'right')
        place(root, root.children.slice(split), 'left')
      } else place(node, node.children, node.side)
      node.x = down ? node.v : node.u
      node.y = down ? node.u : node.v
      minX = Math.min(minX, node.x - node.width / 2)
      minY = Math.min(minY, node.y - node.height / 2)
      maxX = Math.max(maxX, node.x + node.width / 2)
      maxY = Math.max(maxY, node.y + node.height / 2)
    }
    for (const node of order) { node.x -= minX; node.y -= minY }

    // 同一组兄弟只绘制一根主干。单个孩子直接相连，不引入多余的折线。
    const point = (u, v) => down ? (v - minX) + ' ' + (u - minY) : (u - minX) + ' ' + (v - minY)
    const paths = groups.map(({ parent, children, sign }) => {
      const start = parent.u + sign * parent.length / 2
      const end = start + sign * parent.step
      const mid = (start + end) / 2
      const first = children[0].v, last = children.at(-1).v
      let d = 'M' + point(start, parent.v)
      if (children.length === 1) d += 'L' + point(end, first)
      else {
        const r = balanced ? Math.min(10, parent.step / 4, (last - first) / 2) : 0
        d += 'L' + point(mid, parent.v) + 'M' + point(mid, first + r) + 'L' + point(mid, last - r)
        for (const { v } of children) {
          const bend = v === first ? r : v === last ? -r : 0
          d += 'M' + point(mid, v + bend)
          if (bend) d += 'Q' + point(mid, v) + ' ' + point(mid + sign * r, v)
          d += 'L' + point(end, v)
        }
      }
      return { d, branch: parent.branch }
    })
    return { nodes, paths, width: maxX - minX, height: maxY - minY }
  }

  PaperOutline.layoutMap = layoutMap
})()
