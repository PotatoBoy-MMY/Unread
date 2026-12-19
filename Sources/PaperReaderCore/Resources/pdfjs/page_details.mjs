// 整页预览和高清分块共用单块上限。额外画布只覆盖当前窗口内的纸面。
export const MAX_CANVAS_PIXELS = 8 * 1024 * 1024;
const IDLE_DELAY_MS = 90;

function visibleTiles(page, bounds, ratio) {
  // 用页面内的设备像素计算交集和分块边界，避免滚动后出现小数像素接缝。
  const left = Math.max(0, Math.floor((bounds.left - page.left) * ratio));
  const top = Math.max(0, Math.floor((bounds.top - page.top) * ratio));
  const right = Math.ceil((Math.min(page.right, bounds.right) - page.left) * ratio);
  const bottom = Math.ceil((Math.min(page.bottom, bounds.bottom) - page.top) * ratio);
  if (right <= left || bottom <= top) {
    return [];
  }

  const tileWidth = Math.min(4096, right - left);
  const tileHeight = Math.min(4096, Math.floor(MAX_CANVAS_PIXELS / tileWidth));
  const tiles = [];
  for (let y = top; y < bottom; y += tileHeight) {
    for (let x = left; x < right; x += tileWidth) {
      tiles.push({ x, y, width: Math.min(tileWidth, right - x), height: Math.min(tileHeight, bottom - y) });
    }
  }
  return tiles;
}

export function installPageDetails(viewer, { finishedState, annotationMode }) {
  const { container, eventBus } = viewer;
  const active = new Map();
  let timer = null;

  function discard(view) {
    const detail = active.get(view);
    if (!detail) {
      return;
    }
    active.delete(view);
    detail.task?.cancel();
    for (const canvas of detail.canvases) {
      canvas.remove();
      canvas.width = canvas.height = 0;
    }
  }

  async function render(view, bounds, ratio) {
    const { canvas: preview, viewport, pdfPage } = view;
    if (active.has(view) || view.renderingState !== finishedState || !preview?.isConnected) {
      return;
    }
    const page = preview.getBoundingClientRect();
    if (preview.width >= Math.floor(page.width * ratio) && preview.height >= Math.floor(page.height * ratio)) {
      return;
    }

    const tiles = visibleTiles(page, bounds, ratio);
    if (!tiles.length) {
      return;
    }
    const detail = { task: null, canvases: [] };
    active.set(view, detail);
    try {
      for (const { x, y, width, height } of tiles) {
        const canvas = document.createElement("canvas");
        detail.canvases.push(canvas);
        canvas.width = width;
        canvas.height = height;
        canvas.className = "pr-page-detail";
        canvas.setAttribute("aria-hidden", "true");
        Object.assign(canvas.style, {
          left: `${x / ratio}px`, top: `${y / ratio}px`,
          width: `${width / ratio}px`, height: `${height / ratio}px`,
          pointerEvents: "none",
        });

        // 复用整页的旋转、配色和可选内容，只平移绘制原点，不放大预览位图。
        detail.task = pdfPage.render({
          canvasContext: canvas.getContext("2d", { alpha: false }),
          viewport,
          transform: [ratio, 0, 0, ratio, -x, -y],
          annotationMode,
          annotationCanvasMap: new Map(),
          optionalContentConfigPromise: viewer.optionalContentConfigPromise,
          pageColors: view.pageColors,
        });
        await detail.task.promise;
        detail.task = null;
        if (active.get(view) !== detail) {
          return;
        }
        if (view.canvas !== preview || view.viewport !== viewport || !preview.isConnected) {
          discard(view);
          return;
        }
        // 放在原画布之后，沿用扫描页滤镜，保持选区、链接和批注层在上方。
        preview.after(canvas);
      }
    } catch (error) {
      if (active.get(view) === detail) {
        detail.task = null;
        discard(view);
        console.warn("Unable to render PDF page detail.", error);
      }
    }
  }

  function schedule() {
    if (timer !== null || document.hidden) {
      return;
    }
    timer = setTimeout(() => {
      timer = null;
      const { left, top } = container.getBoundingClientRect();
      const bounds = { left, top, right: left + container.clientWidth, bottom: top + container.clientHeight };
      for (const view of viewer.getCachedPageViews()) {
        void render(view, bounds, window.devicePixelRatio || 1);
      }
    }, IDLE_DELAY_MS);
  }

  function clear() {
    clearTimeout(timer);
    timer = null;
    for (const view of active.keys()) {
      discard(view);
    }
  }

  function invalidate() {
    clear();
    schedule();
  }

  eventBus.on("pagerender", ({ source }) => discard(source));
  eventBus.on("pagerendered", schedule);
  eventBus.on("scalechanging", invalidate);
  container.addEventListener("scroll", invalidate, { passive: true });
  window.addEventListener("resize", invalidate);
  window.addEventListener("pagehide", clear);
  window.addEventListener("pageshow", schedule);
  document.addEventListener("visibilitychange", invalidate);
  return invalidate;
}
