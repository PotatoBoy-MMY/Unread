// 由 swift run PaperReaderSmokeTests --note-editor 在应用的真实 WebKit 页面中执行。
(() => {
  const $ = selector => document.querySelector(selector)
  const all = selector => [...document.querySelectorAll(selector)]
  function check(condition, message) {
    if (!condition) throw Error(message)
  }
  function verify(fn) {
    const errors = []
    function report(e) { errors.push(e.message + ' ' + e.lineno) }
    window.addEventListener('error', report)
    try {
      fn()
      check(!errors.length, errors.join('\n'))
      return 'ok'
    } catch (e) {
      return e.message + '\n' + e.stack + '\n' + errors.join('\n')
    } finally {
      window.removeEventListener('error', report)
    }
  }
  const switchTo = mode => $('#noteBar [data-mode="' + mode + '"]').click()
  function input(value) {
    const field = document.activeElement
    check(field.tagName === 'TEXTAREA', 'Expected a focused topic, found ' + field.tagName)
    field.value = value
    field.setSelectionRange(value.length, value.length)
    field.dispatchEvent(new InputEvent('input', { bubbles: true, data: value }))
  }
  function key(key, code = key, modifiers = {}) {
    document.activeElement.dispatchEvent(new KeyboardEvent('keydown', {
      key, code, bubbles: true, cancelable: true, ...modifiers
    }))
  }
  const cmd = { metaKey: true }
  const shift = { shiftKey: true }
  const cmdShift = { metaKey: true, shiftKey: true }
  const titles = () => workspace.tree.rows.map(row => row.title).join('/')

  function pasteText(text, files = []) {
    const event = new Event('paste', { bubbles: true, cancelable: true })
    Object.defineProperty(event, 'clipboardData', { value: { files, getData: type => type === 'text/plain' ? text : '' } })
    document.activeElement.dispatchEvent(event)
    return event.defaultPrevented
  }

  function verifyClipboard(width) {
    const session = 'notes-' + width
    loadMarkdown('', { key: session, session, autofocus: true, title: '测试', canRename: true })
    const context = new MouseEvent('contextmenu', { bubbles: true, cancelable: true })
    document.activeElement.dispatchEvent(context)
    check(!context.defaultPrevented && $('#popup').hidden, 'The native Paste menu was blocked')
    input('甲乙丙')
    document.activeElement.setSelectionRange(1, 2)
    check(pasteText('😀证据', [{ type: 'image/png' }]), 'Plain text paste was not handled')
    check(getMarkdown() === '- 甲😀证据丙' && document.activeElement.selectionStart === 5, 'Wrong selection or mixed paste')
    noteShortcut('undo')
    check(getMarkdown() === '- 甲乙丙' && document.activeElement.selectionStart === 1 &&
      document.activeElement.selectionEnd === 2, 'Paste undo lost preceding typing or selection')
    check(!pasteNoteText('旧窗口', session + '-stale') && getMarkdown() === '- 甲乙丙', 'Stale page accepted a paste')
    check(pasteNoteText('一\r\n\t二\r\n三', session), 'Native multiline paste failed')
    check(getMarkdown() === '- 甲一\n  - 二\n- 三丙' && document.activeElement.selectionStart === 1, 'Wrong multiline selection split')
    noteShortcut('note')
    check(pasteText('第一行\r\n\r\n第二行'), 'Description paste was not handled')
    check(document.activeElement.value === '第一行\n\n第二行' && titles() === '甲一/二/三丙', 'Description was split into topics')
    document.activeElement.setSelectionRange(5, 8)
    check(pasteNoteText('新内容', session) && workspace.tree.rows.at(-1).note === '第一行\n\n新内容', 'Description replacement failed')
    switchTo('map')
    check(pasteNoteText('补充', session) && titles().endsWith('三丙补充'), 'Paste on selected map node failed')
    document.activeElement.select()
    check(pasteText('修改') && titles().endsWith('/修改'), 'Pasting during map editing failed')
    switchTo('outline')
    $('#outlinePage .document-name').click()
    check(pasteNoteText('改名', session) && document.activeElement.value === '改名', 'Document title paste failed')
    document.activeElement.blur()
    check(workspace.title === '改名' && titles().endsWith('/修改'), 'Title paste modified the body')
    switchTo('markdown')
    check(!pasteNoteText('意外内容', session), 'Outline intercepted Markdown paste')
    editor.commands.setTextSelection(editor.state.doc.content.size - 1)
    check(editor.view.pasteText('原编辑器粘贴') && getMarkdown().includes('原编辑器粘贴'),
          'Tiptap did not accept text after switching from outline')
  }

  function drag(handle, target, fraction = .5) {
    const from = handle.getBoundingClientRect(), to = target.getBoundingClientRect()
    const pointer = (name, x, y) => handle.dispatchEvent(new PointerEvent(name, {
      bubbles: true, cancelable: true, pointerId: 77, clientX: x, clientY: y
    }))
    pointer('pointerdown', from.x + 6, from.y + 6)
    pointer('pointermove', to.x + 8, to.y + to.height * fraction)
    pointer('pointerup', to.x + 8, to.y + to.height * fraction)
    // 浏览器会在抬起指针后派发一次 click，拖拽结束时必须避免误聚焦。
    document.body.click()
  }

  function verifyRichMarkdown(width) {
    const math = '$\\begin{pmatrix} x_i & y \\\\ 1 & 2 \\end{pmatrix}$'
    const table = '| 模型 | 结果 |\n  > | --- | --- |\n  > | A | 82% |'
    const doc = '# 示例\n\n<u>内容</u>\n\n' + math + '\n\n$$\n\\sum_{i=1}^n x_i\n$$\n\n' +
      '- [x] 第一组\n  > ' + table + '\n  - ## 子主题\n- [ ] 再核对\n'
    loadMarkdown(doc, { key: 'rich-' + width })
    check(!editor.commands.undo(), 'Rich text undo leaked a previous document')
    editor.commands.insertContent('校订')
    const saved = getMarkdown()
    for (const expected of ['校订', '<u>内容</u>', math, '\\sum_{i=1}^n x_i', table, '- [x] 第一组', '- [ ] 再核对']) {
      check(saved.includes(expected), 'Rich edit lost ' + expected + '\n' + saved)
    }
    switchTo('outline')
    const rows = workspace.tree.rows
    check(rows.length === 4 && rows[2].depth === 2 && rows[2].heading === 2, 'List heading split off on rich edit')
    check(rows[1].task && rows[3].task === false && $('#outlinePage table'), 'Table or tasks flattened by rich edit')
  }

  function verifyTopicActions(width) {
    const md = '- 研究问题\n  - 证据\n    > 第 3 页\n- 结论\n- 待验证'
    loadMarkdown(md, { key: 'drag-' + width, mode: 'outline' })
    const lines = () => all('#outlinePage .topic-line')
    drag(lines()[0].querySelector('.dot'), lines()[2])
    check(getMarkdown() === '- 结论\n  - 研究问题\n    - 证据\n      > 第 3 页\n- 待验证', 'Drag dropped a child or note: ' + getMarkdown())
    drag(lines()[0].querySelector('.dot'), lines()[2])
    check(titles() === '结论/研究问题/证据/待验证', 'Drag created a cycle')
    switchTo('map')
    const nodes = () => all('#mapWorld .map-node:not(.center)')
    const findNode = text => nodes().find(node => node.querySelector('.title').textContent === text)
    drag(findNode('研究问题'), $('#mapWorld .center'))
    check(titles() === '结论/待验证/研究问题/证据' && workspace.tree.rows[2].depth === 0,
          'Dragging to map root should promote a branch')
    noteShortcut('undo')
    drag(findNode('研究问题'), findNode('待验证'), .9)
    check(titles() === '结论/待验证/研究问题/证据', 'Map drag did not move the whole branch: ' + getMarkdown())
    findNode('待验证').dispatchEvent(new MouseEvent('dblclick', { bubbles: true }))
    input('已验证')
    key('Escape')
    check(getMarkdown().includes('已验证'), 'Double-click edit lost the map label')
    key('Delete')
    check(!getMarkdown().includes('已验证') && getMarkdown().includes('第 3 页'), 'Map delete removed the wrong node')
    noteShortcut('undo')
    check(getMarkdown().includes('已验证'), 'Map undo lost deleted topic')
    const scale = workspace.map.scale
    $('[data-cmd="zoomIn"]').click()
    check(workspace.map.scale > scale, 'Zoom did not respond')
    $('[data-cmd="actualSize"]').click()
    check(workspace.map.scale === 1, 'Actual size command did not reset zoom')
    switchTo('outline')
    lines()[0].querySelector('.topic-options').click()
    check(!$('#popup').hidden, 'Topic menu missing')
    $('#popup [data-cmd="duplicate"]').click()
    check(titles().startsWith('结论/结论/'), 'Duplicate did not act on the chosen topic')
    key('/', 'Slash', cmd)
    check($('#shortcutList').open, 'Keyboard reference did not open')
    $('#shortcutList button').click()
    check(!$('#shortcutList').open, 'Keyboard reference did not close')
    loadMarkdown('', { key: 'paste-' + width, autofocus: true })
    pasteText('第一条\n\t子主题\n第二条')
    check(getMarkdown() === '- 第一条\n  - 子主题\n- 第二条', 'Outline paste lost indentation')
    check(document.activeElement.value === '第二条', 'Paste did not restore the caret')
    const firstUnchanged = lines()[0]
    key('Enter')
    const typedPrefix = value => {
      const field = document.activeElement
      field.value = value
      field.dispatchEvent(new InputEvent('input', { bubbles: true, data: ' ', inputType: 'insertText' }))
    }
    typedPrefix('## ')
    input('章节')
    key('Enter')
    typedPrefix('[ ] ')
    input('补充')
    check(getMarkdown().endsWith('- ## 章节\n- [ ] 补充'), 'Heading or task input rule failed')
    check(firstUnchanged === lines()[0], 'An unrelated row was rebuilt')
    noteShortcut('undo')
    check(lines().at(-1).querySelector('textarea').value === '', 'Undo left stale text in a reused input')
    noteShortcut('redo')
    check(lines().at(-1).querySelector('textarea').value === '补充', 'Redo left stale text in a reused input')
    key(']', 'BracketRight', cmd)
    check(workspace.tree.root && lines().length === 1, 'Focus shortcut did not isolate the topic')
    key('[', 'BracketLeft', cmd)
    check(!workspace.tree.root && lines().length === 5, 'Scope was not restored')
  }

  window.verifyOutlineLoading = source => verify(() => {
    const original = '# 研究问题\n\n' + source + ' [原文](paperreader-page://3)\n\n- 第一项\n  - 子项\n\n## 公式\n\n$$\nx^2\n$$\n\n| a | b |\n| --- | --- |\n| 1 | 2 |\n'
    loadMarkdown(original, { key: 'legacy', title: '原笔记' })
    check(workspace.mode === 'markdown', 'Existing Markdown should open in the original editor')
    switchTo('outline')
    check(all('#outlinePage .topic-line').length === 4, 'Unexpected hierarchy: ' + titles())
    check($('#outlinePage math') && $('#outlinePage table'), 'Math and table missing under their heading')
    $('#outlinePage a[data-jump-page]').click()
    $('#outlinePage a[href^="paperreader-source:"]').click()
    $('#outlinePage .topic-fold').click()
    check(all('#outlinePage .topic-line').length === 1, 'Folding must hide all descendants')
    $('#outlinePage .topic-fold').click()
    $('#outlinePage .dot').click()
    check(!$('#breadcrumbs').hidden && workspace.tree.root, 'Clicking the bullet must focus a branch')
    switchTo('map')
    check($('#mapWorld .center').textContent.includes('研究问题'), 'Focused title must be the map root')
    $('#mapWorld a[data-jump-page]').click()
    $('#mapWorld a[href^="paperreader-source:"]').click()
    check($('#mapWorld .connectors path').getTotalLength() > 0, 'Missing map edges')
    check(!$('#mapWorld .connectors path').getAttribute('d').includes('NaN'), 'Invalid map geometry')
    $('#breadcrumbs button').click()
    check(!workspace.tree.root, 'Return to full note failed')
    switchTo('markdown')
    check(getMarkdown() === original, 'Switching views modified the source text')
  })

  window.verifyMapLayout = (width, sample) => verify(() => {
    const chain = '- 1\n  - \n    - '
    const options = { mode: 'map', title: '笔记', key: 'chain-' + width }
    loadMarkdown(chain, options)
    const map = workspace.map
    const view = $('#mapView')
    const rect = node => node.getBoundingClientRect()
    const center = node => rect(node).top + rect(node).height / 2
    const nodes = () => [...map.nodes.values()]
    const root = () => $('#mapWorld .center')
    check(view.dataset.layout === 'logic' && view.dataset.palette === 'auto', 'Wrong map defaults')
    check(nodes().length === 4 && !$('#mapWorld .selected'), 'Unexpected initial selection or missing empty nodes')
    for (const node of nodes()) {
      check(Math.abs(center(node) - center(root())) < 1, 'Single branch must stay on one horizontal axis')
      check(rect(node).left >= 0 && rect(node).right <= width, 'Chain clipped at ' + width)
      const style = getComputedStyle(node)
      check(style.backgroundColor !== 'rgba(0, 0, 0, 0)', 'Missing node box')
      if (Number(node.dataset.level) >= 2) check(style.boxShadow !== 'none', 'Missing child border')
    }
    check(getMarkdown() === chain, 'Viewing an empty topic must not write its placeholder')
    loadMarkdown(sample, { ...options, key: 'research-' + width, title: '论文精读' })
    check(nodes().length === 40, 'Expected a root plus 39 topics')
    const byTitle = title => nodes().find(node => node.querySelector('.title')?.textContent === title)
    const choose = (key, value) => {
      $(key === 'layout' ? '#mapLayout' : '#mapPalette').click()
      const button = $('#mapOptions [data-' + key + '="' + value + '"]')
      check(!$('#mapOptions').hidden && rect(button).width > 0, 'Missing choice: ' + value)
      check(rect($('#mapOptions')).left >= 0 && rect($('#mapOptions')).right <= width, 'Map options clipped')
      button.click()
      check(view.dataset[key] === value && button.getAttribute('aria-pressed') === 'true', 'Choice did not apply')
    }
    function verifyFit() {
      $('[data-cmd="fit"]').click()
      const boxes = nodes().map(rect)
      const bounds = rect(view), bar = rect($('.map-tools'))
      for (const [i, box] of boxes.entries()) {
        check(box.left >= bounds.left && box.right <= bounds.right && box.top >= bounds.top && box.bottom <= bounds.bottom, 'Fit lost an item')
        check(box.right < bar.left || box.bottom < bar.top, 'Map toolbar obscures a fitted topic')
        check(boxes.slice(i + 1).every(b => b.left > box.right || b.right < box.left || b.top > box.bottom || b.bottom < box.top),
              'Overlapping nodes in ' + view.dataset.layout)
      }
      const edges = all('#mapWorld path[d]').filter(path => path.parentNode.classList.contains('connectors'))
      check(edges.length > 0 && edges.every(edge => edge.getTotalLength() > 0 && !/NaN|Infinity/.test(edge.getAttribute('d'))),
            'Invalid connectors')
      if (view.dataset.layout === 'logic') check(!edges.some(path => /[QC]/i.test(path.getAttribute('d'))), 'Expected right angles')
    }
    verifyFit()
    check(nodes().slice(1).every(n => rect(n).left > rect(root()).right), 'Logic branches must all face right')
    byTitle('分层检索').click()
    key('ArrowLeft')
    check(workspace.active === byTitle('方法设计').dataset.topic, 'Left must follow the parent edge')
    key('ArrowDown')
    check(workspace.active === byTitle('实验设置').dataset.topic, 'Down must navigate to the next sibling')
    key('ArrowRight')
    check(workspace.active === byTitle('对照组').dataset.topic, 'Right must follow a child edge')
    for (const color of ['white', 'color', 'paper', 'night', 'auto']) choose('palette', color)
    choose('layout', 'balanced')
    verifyFit()
    const countRight = () => all('#mapWorld [data-level="1"][data-side="right"]').length
    check(countRight() === 2, 'Unbalanced branch allocation')
    const method = () => byTitle('方法设计')
    const anchor = rect(method())
    method().querySelector('.map-fold').click()
    check(nodes().length === 30 && method().querySelector('.map-fold').textContent === '10', 'Collapsed count lost descendants')
    check(countRight() === 3, 'Folding did not rebalance visible nodes')
    check(Math.abs(rect(method()).x - anchor.x) < 2 && Math.abs(rect(method()).y - anchor.y) < 2, 'Folded node jumped away')
    method().querySelector('.map-fold').click()
    choose('layout', 'left')
    verifyFit()
    check(nodes().slice(1).every(n => rect(n).right < rect(root()).left), 'Left-facing branches reversed')
    choose('layout', 'down')
    verifyFit()
    check(nodes().slice(1).every(n => rect(n).top > rect(root()).bottom), 'Down-facing tree must start at top')
    byTitle('实验设置').click()
    key('ArrowDown')
    check(workspace.active === byTitle('对照组').dataset.topic, 'Down must follow a child edge in a vertical chart')
    key('ArrowUp')
    check(workspace.active === byTitle('实验设置').dataset.topic, 'Up must follow the parent edge in a vertical chart')
    choose('layout', 'logic')
    $('#mapScale').click()
    $('#mapZoom').value = '125'
    $('#mapZoom').dispatchEvent(new Event('input'))
    check(map.scale === 1.25 && $('#mapScale').textContent === '125%', 'Scale control not applied')
    $('#mapScale').click()
    map.pan(-180, -160)
    $('[data-cmd="centerMap"]').click()
    check(Math.abs(rect(root()).left + rect(root()).width / 2 - map.area().w / 2) < 2, 'Center root failed')
    check(getMarkdown() === sample && !workspace.tree.past.length, 'Map display settings altered note content or undo')
    // 原来宽度为零（如保活的阅读标签页），随后再展开时也要能重排。
    const initialWidth = view.style.width
    view.style.width = '0px'
    loadMarkdown(chain, { ...options, key: 'collapsed-' + width })
    view.style.width = initialWidth
    map.relayout(undefined, true)
    check(nodes().length === 4 && map.geometry.nodes.size === 4, 'Map did not recover after a zero-width mount')
    if (width === 960) {
      loadMarkdown(sample, { ...options, key: 'resize-' + width })
      view.style.width = '340px'
      map.relayout(undefined, true)
      verifyFit()
      check(view.dataset.layout === 'logic', 'Resizing changed the user-selected layout')
      view.style.width = initialWidth
      map.relayout(undefined, true)
    }
  })

  window.verifyOutlineEditing = width => verify(() => {
    loadMarkdown('', { title: '神经网络与表示学习', key: 'empty-' + width, autofocus: true })
    check(workspace.mode === 'outline', 'Blank note did not open as an outline')
    check(innerWidth === width, 'Wrong viewport size: ' + innerWidth)
    check($('#noteBar').scrollWidth <= width && $('#outlineView').scrollWidth <= width, 'Narrow toolbar or outline overflow')
    key('Enter', 'Enter', { isComposing: true })
    check(workspace.tree.rows.length === 1, 'Candidate confirmation inserted a line')
    input('研究问题')
    key('Enter')
    input('证据')
    key('Tab')
    key('Enter')
    input('结论')
    check(getMarkdown() === '- 研究问题\n  - 证据\n  - 结论', 'Bad nested output ' + getMarkdown())
    key('ArrowUp', 'ArrowUp', cmdShift)
    check(titles() === '研究问题/结论/证据', 'Moving a topic failed')
    key('Enter', 'Enter', shift)
    input('数据\n\n分析 $x^2$')
    key('Enter', 'Enter', shift)
    check($('#outlinePage .note math'), 'Leaving the description should render math')
    key('l', 'KeyL', cmdShift)
    key('k', 'KeyK', cmdShift)
    check($('#outlinePage [aria-checked="true"]'), 'Task completion failed')
    key('z', 'KeyZ', cmd)
    check($('#outlinePage [aria-checked="false"]'), 'Task undo failed')
    key('z', 'KeyZ', cmdShift)
    check($('#outlinePage [aria-checked="true"]'), 'Task redo failed')
    const before = getMarkdown()
    switchTo('map')
    check($('#mapView').dataset.layout === 'logic', 'Default layout must not switch when the sidebar is narrow')
    if (width < 600) check(workspace.map.scale >= .9, 'Narrow map text too small')
    const center = $('#mapWorld .center').getBoundingClientRect()
    check(center.width > 0 && center.left > 0 && center.right <= width, 'Map center off screen')
    key('Tab')
    input('误差范围')
    key('Enter')
    check(!workspace.fields.input && titles() === '研究问题/结论/误差范围/证据', 'Enter while editing should only commit')
    key('Enter')
    check(workspace.fields.input && titles() === '研究问题/结论/误差范围//证据', 'Enter on selected node should add a sibling')
    noteShortcut('undo')
    check(titles() === '研究问题/结论/误差范围/证据', 'Tab in map must create a child: ' + titles())
    key('m', 'KeyM', { metaKey: true, shiftKey: true, altKey: true })
    check(workspace.mode === 'outline' && all('#outlinePage .topic-line').length === 4, 'Map changes lost')
    noteShortcut('undo')
    check(getMarkdown() === before + '\n    - ' || titles() === '研究问题/结论//证据', 'Expected undo of typed title')
    noteShortcut('undo')
    check(getMarkdown() === before, 'Shared undo failed')
    const active = $('#outlinePage .title textarea')
    active.focus()
    active.select()
    key('b', 'KeyB', cmd)
    check(getMarkdown().startsWith('- **研究问题**'), 'Formatting selection failed')
    const data = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='
    insertImage(data)
    check($('#outlinePage img') && getMarkdown().includes(data), 'Image missing from description')
    key('Enter', 'Enter', shift)
    check(!document.activeElement.value.includes('base64'), 'Image data leaked into a field')
    input(document.activeElement.value + '\n\n说明')
    check(getMarkdown().includes(data) && getMarkdown().includes('说明'), 'Editing note lost an image')
    const revised = getMarkdown()
    switchTo('markdown')
    switchTo('outline')
    check(getMarkdown() === revised, 'Markdown switch lost outline changes')
    verifyRichMarkdown(width)
    verifyTopicActions(width)
    verifyClipboard(width)
    loadMarkdown('', { key: 'new-' + width, autofocus: true })
    noteShortcut('undo')
    check(!getMarkdown(), 'Undo crossed into another note')
    input('完成测试')
  })
  return 'ready'
})()
