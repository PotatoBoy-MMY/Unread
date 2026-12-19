//
//  viewer.js
//  PaperReaderCore
//
//  作用：Dark PDF.js 暗色阅读渲染桥接脚本，驱动页面渲染、缩放、划词归一化坐标提取、高亮叠层、点击高亮命中、目录提取、页内查找与沉浸模式悬浮滚动条。
//  运行：由 viewer.html 作为 ES Module 加载于 WKWebView 内。
//  输入：来自 DarkPDFJSReaderRepresentable 的 JS 调用（goToPage/setScale/find/setAnnotations/clearSelection/setImmersiveMode）。
//  输出：通过 webkit.messageHandlers.paperReader 向 Swift 发送页面、缩放、选区、高亮点击、目录与查找状态；沉浸模式下按滑动方向呈现可拖拽悬浮滚动条。
//  注意事项：selectionRects 与 annotation rects 均统一转换为 PDFKit 一致的左下角原点 [0,1] 归一化坐标，并过滤容器级异常大矩形；悬浮滚动条位于 #viewerContainer 之外以免干扰划词事件。
//

import * as pdfjsLib from "./build/pdf.mjs";
import { paperReaderSetActiveTheme } from "./build/dark_color_mapper.mjs";
import { installPageDetails, MAX_CANVAS_PIXELS } from "./page_details.mjs";
import {
  EventBus,
  FindState,
  LinkTarget,
  PDFFindController,
  PDFLinkService,
  PDFViewer,
  RenderingStates,
} from "./web/pdf_viewer.mjs";

const DARK_BACKGROUND = "#262a33";
const DARK_FOREGROUND = "#e0e4ec";
const DEFAULT_SCALE = "page-width";
const MIN_SCALE = 0.4;
const MAX_SCALE = 4.0;
const MAX_SELECTION_TEXT_LENGTH = 8000;
const SELECTION_DEBOUNCE_MS = 120;
const SCANNED_DARK_PAGE_CLASS = "paperReaderScannedDarkPage";
const SCANNED_LIGHT_PAGE_CLASS = "paperReaderScannedLightPage";
const SCANNED_PAGE_SAMPLE_SIZE = 32;
const SCANNED_PAGE_AVERAGE_LUMINANCE_THRESHOLD = 0.70;
const SCANNED_PAGE_BRIGHT_RATIO_THRESHOLD = 0.45;
const SCANNED_PAGE_DARK_RATIO_LIMIT = 0.35;
const SCANNED_PAGE_BRIGHT_LUMINANCE = 0.80;
const SCANNED_PAGE_DARK_LUMINANCE = 0.25;
const IMMERSIVE_CLASS = "paperReaderImmersive";
const SCROLLBAR_IDLE_HIDE_DELAY_MS = 1600;
const SCROLLBAR_HOVER_EXIT_HIDE_DELAY_MS = 650;
const SCROLLBAR_DRAG_END_HIDE_DELAY_MS = 850;
const SCROLLBAR_FADE_OUT_MS = 320;
const SCROLLBAR_DELTA_THRESHOLD = 0.5;
const SCROLLBAR_AXIS_DOMINANCE_RATIO = 0.35;
const SCROLLBAR_START_INSET = 6;
const SCROLLBAR_END_INSET = 6;
const SCROLLBAR_CORNER_INSET = 16;
const SCROLLBAR_MIN_THUMB_LENGTH = 32;

pdfjsLib.GlobalWorkerOptions.workerSrc = new URL(
  "./build/pdf.worker.mjs",
  import.meta.url
).href;

const container = document.getElementById("viewerContainer");
const viewerElement = document.getElementById("viewer");
const statusElement = document.getElementById("status");
const verticalScrollbarElement = document.getElementById("prScrollbarVertical");
const verticalThumbElement = document.getElementById("prScrollbarVerticalThumb");
const horizontalScrollbarElement = document.getElementById("prScrollbarHorizontal");
const horizontalThumbElement = document.getElementById("prScrollbarHorizontalThumb");
const eventBus = new EventBus();
const linkService = new PDFLinkService({
  eventBus,
  externalLinkTarget: LinkTarget.BLANK,
  ignoreDestinationZoom: true,
});
const findController = new PDFFindController({
  eventBus,
  linkService,
});

const annotationMode = pdfjsLib.AnnotationMode.ENABLE_FORMS;
const pdfViewer = new PDFViewer({
  container,
  viewer: viewerElement,
  eventBus,
  linkService,
  findController,
  removePageBorders: true,
  imageResourcesPath: "./web/images/",
  annotationMode,
  maxCanvasPixels: MAX_CANVAS_PIXELS,
  enableHWA: true,
});

linkService.setViewer(pdfViewer);
window.paperReaderPDFViewer = pdfViewer;
const invalidatePageDetails = installPageDetails(pdfViewer, {
  finishedState: RenderingStates.FINISHED,
  annotationMode,
});

let pdfDocument = null;
let applyingSwiftScale = false;
let selectionDebounceID = null;
let selectionCommitFrameID = null;
let suppressSelectionUntilPointerUp = false;
let isPointerSelecting = false;
let hasSelectionChangeDuringPointer = false;
let selectionTextAtPointerDown = "";
let pageWidthScale = 1;
let scannedPageSampleCanvas = null;
const annotationsByPage = new Map();
let lastFindQuery = "";
let pointerDownPoint = null;
let annotationPopoverOpen = false;
let quickToggleMayBeOpen = false;
let activePaperTheme = {
  preset: "classicDark",
  isDark: true,
  background: [38, 42, 51],
  foreground: [224, 228, 236],
  canvasBackground: [28, 31, 38],
  backgroundHex: DARK_BACKGROUND,
  foregroundHex: DARK_FOREGROUND,
  canvasBackgroundHex: "#1c1f26",
  scannedDarkFilter: null,
};
const searchParams = new URLSearchParams(window.location.search);
let isImmersiveMode = searchParams.get("immersive") === "1";
let scrollbarGeometrySeeded = false;
let lastScrollLeft = 0;
let lastScrollTop = 0;
let lastClientWidth = 0;
let lastClientHeight = 0;
let lastScrollWidth = 0;
let lastScrollHeight = 0;
let suppressingScrollbarFlash = false;

const scrollbarAxisStates = {
  vertical: {
    axis: "vertical",
    trackElement: verticalScrollbarElement,
    thumbElement: verticalThumbElement,
    metrics: { isScrollable: false, thumbStart: 0, thumbLength: 0 },
    endInset: SCROLLBAR_END_INSET,
    isVisible: false,
    isInteractive: false,
    isHovered: false,
    isDragging: false,
    activePointerId: null,
    dragStartCoord: 0,
    dragStartThumbStart: 0,
    hideTimerId: null,
    interactiveTimerId: null,
  },
  horizontal: {
    axis: "horizontal",
    trackElement: horizontalScrollbarElement,
    thumbElement: horizontalThumbElement,
    metrics: { isScrollable: false, thumbStart: 0, thumbLength: 0 },
    endInset: SCROLLBAR_END_INSET,
    isVisible: false,
    isInteractive: false,
    isHovered: false,
    isDragging: false,
    activePointerId: null,
    dragStartCoord: 0,
    dragStartThumbStart: 0,
    hideTimerId: null,
    interactiveTimerId: null,
  },
};

function postMessage(name, payload = {}) {
  window.webkit?.messageHandlers?.paperReader?.postMessage({
    name,
    ...payload,
  });
}

function setStatus(text) {
  statusElement.textContent = text;
  statusElement.hidden = false;
}

function hideStatus() {
  statusElement.hidden = true;
}

function reportError(error, fallback = "Failed to load PDF.") {
  const message = error?.message ?? String(error ?? fallback);
  console.error(error);
  setStatus(message);
  postMessage("error", { message });
}

function pdfURLFromLocation() {
  const file = searchParams.get("file");
  if (!file) {
    throw new Error("Missing PDF file parameter.");
  }
  return new URL(file, window.location.href).href;
}

function initialPageIndexFromLocation() {
  const value = Number(searchParams.get("page") ?? "0");
  return Number.isFinite(value) ? Math.max(0, Math.round(value)) : 0;
}

function initialZoomScaleFromLocation() {
  const value = Number(searchParams.get("zoom") ?? "1");
  return Number.isFinite(value) && value > 0 ? value : 1;
}

function clampScale(scale) {
  return Math.min(MAX_SCALE, Math.max(MIN_SCALE, scale));
}

function currentRelativeScale() {
  const currentScale = Number.isFinite(pdfViewer.currentScale) ? pdfViewer.currentScale : pageWidthScale;
  return pageWidthScale > 0 ? currentScale / pageWidthScale : 1;
}

function pageCanvasForRenderedPage(pageView) {
  return pageView?.canvas ?? pageView?.div?.querySelector?.(".canvasWrapper > canvas") ?? null;
}

function luminanceFromRGB(red, green, blue) {
  return (0.2126 * red + 0.7152 * green + 0.0722 * blue) / 255;
}

function metricsForCanvasBrightness(canvas) {
  if (!canvas?.width || !canvas?.height) {
    return null;
  }

  scannedPageSampleCanvas ||= document.createElement("canvas");
  scannedPageSampleCanvas.width = SCANNED_PAGE_SAMPLE_SIZE;
  scannedPageSampleCanvas.height = SCANNED_PAGE_SAMPLE_SIZE;

  const context = scannedPageSampleCanvas.getContext("2d", { willReadFrequently: true });
  context.clearRect(0, 0, SCANNED_PAGE_SAMPLE_SIZE, SCANNED_PAGE_SAMPLE_SIZE);
  context.drawImage(canvas, 0, 0, SCANNED_PAGE_SAMPLE_SIZE, SCANNED_PAGE_SAMPLE_SIZE);

  const data = context.getImageData(0, 0, SCANNED_PAGE_SAMPLE_SIZE, SCANNED_PAGE_SAMPLE_SIZE).data;
  let luminanceSum = 0;
  let brightCount = 0;
  let darkCount = 0;
  let pixelCount = 0;

  for (let index = 0; index < data.length; index += 4) {
    if (data[index + 3] === 0) {
      continue;
    }

    const luminance = luminanceFromRGB(data[index], data[index + 1], data[index + 2]);
    luminanceSum += luminance;
    pixelCount += 1;

    if (luminance > SCANNED_PAGE_BRIGHT_LUMINANCE) {
      brightCount += 1;
    } else if (luminance < SCANNED_PAGE_DARK_LUMINANCE) {
      darkCount += 1;
    }
  }

  if (pixelCount === 0) {
    return null;
  }

  return {
    averageLuminance: luminanceSum / pixelCount,
    brightRatio: brightCount / pixelCount,
    darkRatio: darkCount / pixelCount,
  };
}

function isLikelyBrightScannedPage({ averageLuminance, brightRatio, darkRatio }) {
  return averageLuminance > SCANNED_PAGE_AVERAGE_LUMINANCE_THRESHOLD
    && brightRatio > SCANNED_PAGE_BRIGHT_RATIO_THRESHOLD
    && darkRatio < SCANNED_PAGE_DARK_RATIO_LIMIT;
}

function rgbTripleToHex(triple, fallback) {
  if (!Array.isArray(triple) || triple.length !== 3) {
    return fallback;
  }
  const channels = triple.map(value => Math.max(0, Math.min(255, Math.round(Number(value) || 0))));
  return `#${channels.map(value => value.toString(16).padStart(2, "0")).join("")}`;
}

function applyPaperTheme(theme, { rerender = true } = {}) {
  const isDark = theme?.isDark !== undefined ? Boolean(theme.isDark) : true;
  const background = Array.isArray(theme?.background) && theme.background.length === 3
    ? theme.background.map(value => Math.max(0, Math.min(255, Math.round(Number(value) || 0))))
    : [38, 42, 51];
  const foreground = Array.isArray(theme?.foreground) && theme.foreground.length === 3
    ? theme.foreground.map(value => Math.max(0, Math.min(255, Math.round(Number(value) || 0))))
    : [224, 228, 236];
  const canvasBackground = Array.isArray(theme?.canvasBackground) && theme.canvasBackground.length === 3
    ? theme.canvasBackground.map(value => Math.max(0, Math.min(255, Math.round(Number(value) || 0))))
    : (isDark ? [28, 31, 38] : background);
  const backgroundHex = theme?.backgroundHex || rgbTripleToHex(background, DARK_BACKGROUND);
  const foregroundHex = theme?.foregroundHex || rgbTripleToHex(foreground, DARK_FOREGROUND);
  const canvasBackgroundHex = theme?.canvasBackgroundHex || rgbTripleToHex(canvasBackground, "#1c1f26");
  const scannedDarkFilter = typeof theme?.scannedDarkFilter === "string" && theme.scannedDarkFilter.trim().length > 0
    ? theme.scannedDarkFilter.trim()
    : null;

  activePaperTheme = {
    preset: typeof theme?.preset === "string" ? theme.preset : (isDark ? "classicDark" : "warmPaper"),
    isDark,
    background,
    foreground,
    canvasBackground,
    backgroundHex,
    foregroundHex,
    canvasBackgroundHex,
    scannedDarkFilter,
  };

  paperReaderSetActiveTheme({
    background,
    foreground,
    isDark,
  });

  const rootStyle = document.documentElement.style;
  rootStyle.setProperty("--paper-bg", backgroundHex);
  rootStyle.setProperty("--paper-fg", foregroundHex);
  rootStyle.setProperty("--paper-canvas-bg", canvasBackgroundHex);
  if (scannedDarkFilter) {
    rootStyle.setProperty("--scanned-dark-filter", scannedDarkFilter);
    document.documentElement.dataset.customScannedFilter = "1";
  } else {
    rootStyle.removeProperty("--scanned-dark-filter");
    document.documentElement.dataset.customScannedFilter = "0";
  }
  document.documentElement.dataset.paperPolarity = isDark ? "dark" : "light";

  if (rerender && pdfDocument) {
    invalidatePageDetails();
    pdfViewer.refresh();
  }
}

function updateScannedDarkPageClass(pageView) {
  const pageElement = pageView?.div;
  if (!pageElement) {
    return;
  }

  try {
    const metrics = metricsForCanvasBrightness(pageCanvasForRenderedPage(pageView));
    const isBrightScanned = Boolean(metrics && isLikelyBrightScannedPage(metrics));
    if (activePaperTheme.isDark) {
      pageElement.classList.toggle(SCANNED_DARK_PAGE_CLASS, isBrightScanned);
      pageElement.classList.remove(SCANNED_LIGHT_PAGE_CLASS);
    } else {
      pageElement.classList.remove(SCANNED_DARK_PAGE_CLASS);
      const [bgR, bgG, bgB] = activePaperTheme.background;
      const bgLum = luminanceFromRGB(bgR, bgG, bgB);
      pageElement.classList.toggle(SCANNED_LIGHT_PAGE_CLASS, isBrightScanned && bgLum < 0.92);
    }
  } catch (error) {
    console.warn("Unable to inspect PDF page canvas for dark mode.", error);
    pageElement.classList.remove(SCANNED_DARK_PAGE_CLASS);
    pageElement.classList.remove(SCANNED_LIGHT_PAGE_CLASS);
  }
}

async function installMainThreadWorker() {
  setStatus("Loading PDF engine...");
  const workerModule = await import("./build/pdf.worker.mjs");
  globalThis.pdfjsWorker = {
    WorkerMessageHandler: workerModule.WorkerMessageHandler,
  };
}

function readPDFDataWithXHR(url) {
  return new Promise((resolve, reject) => {
    const request = new XMLHttpRequest();
    request.open("GET", url, true);
    request.responseType = "arraybuffer";
    request.onload = () => {
      if (request.status === 0 || (request.status >= 200 && request.status < 300)) {
        if (request.response) {
          resolve(request.response);
        } else {
          reject(new Error("The PDF file was empty."));
        }
        return;
      }
      reject(new Error(`Failed to read PDF file: ${request.status}`));
    };
    request.onerror = () => reject(new Error("Failed to read local PDF file."));
    request.send();
  });
}

async function readPDFData(url) {
  setStatus("Reading PDF...");
  try {
    const response = await fetch(url);
    if (response.ok || url.startsWith("paperreader-pdfjs:")) {
      return await response.arrayBuffer();
    }
  } catch {
    // WKWebView may reject custom-scheme fetches; XMLHttpRequest is the fallback.
  }
  return readPDFDataWithXHR(url);
}

function reportState() {
  postMessage("state", {
    currentPage: Math.max(0, (pdfViewer.currentPageNumber || 1) - 1),
    pageCount: pdfDocument?.numPages ?? 0,
    zoomScale: currentRelativeScale(),
  });
}

function setScale(scale) {
  setScaleAtPoint(scale, container.clientWidth / 2, container.clientHeight / 2);
}

function setScaleAtPoint(scale, clientX, clientY) {
  const nextRelativeScale = clampScale(scale);
  if (!Number.isFinite(nextRelativeScale)) {
    return;
  }
  const nextScale = pageWidthScale * nextRelativeScale;

  const previousScale = Number.isFinite(pdfViewer.currentScale) ? pdfViewer.currentScale : 1;
  const hasAnchor = Number.isFinite(clientX) && Number.isFinite(clientY);
  const anchorX = hasAnchor ? Math.max(0, Math.min(container.clientWidth, clientX)) : container.clientWidth / 2;
  const anchorY = hasAnchor ? Math.max(0, Math.min(container.clientHeight, clientY)) : container.clientHeight / 2;
  const contentX = container.scrollLeft + anchorX;
  const contentY = container.scrollTop + anchorY;

  applyingSwiftScale = true;
  pdfViewer.currentScale = nextScale;
  window.requestAnimationFrame(() => {
    const appliedScale = Number.isFinite(pdfViewer.currentScale) ? pdfViewer.currentScale : nextScale;
    const scaleRatio = previousScale > 0 ? appliedScale / previousScale : 1;
    if (Number.isFinite(scaleRatio) && scaleRatio > 0) {
      container.scrollLeft = contentX * scaleRatio - anchorX;
      container.scrollTop = contentY * scaleRatio - anchorY;
    }

    syncImmersiveScrollbars({ allowFlash: false });
    applyingSwiftScale = false;
    // 缩放只同步最新缩放比，不触发全量 state 回传，避免每帧重建高亮批注
    postMessage("scaleChanged", {
      zoomScale: currentRelativeScale(),
    });
  });
}

function detectActiveScrollbarAxes({
  deltaX,
  deltaY,
  canScrollVertical,
  canScrollHorizontal,
  threshold = SCROLLBAR_DELTA_THRESHOLD,
  dominanceRatio = SCROLLBAR_AXIS_DOMINANCE_RATIO,
}) {
  const dx = Math.abs(deltaX);
  const dy = Math.abs(deltaY);
  return {
    vertical: Boolean(canScrollVertical && dy >= threshold && (dx < threshold || dy >= dx * dominanceRatio)),
    horizontal: Boolean(canScrollHorizontal && dx >= threshold && (dy < threshold || dx >= dy * dominanceRatio)),
  };
}

function computeScrollbarThumbMetrics({
  contentLength,
  viewportLength,
  origin,
  startInset = SCROLLBAR_START_INSET,
  endInset = SCROLLBAR_END_INSET,
  minThumbLength = SCROLLBAR_MIN_THUMB_LENGTH,
}) {
  const maxOffset = contentLength - viewportLength;
  if (maxOffset <= 1 || viewportLength <= startInset + endInset + 4) {
    return { isScrollable: false, thumbStart: 0, thumbLength: 0 };
  }
  const trackLength = viewportLength - startInset - endInset;
  const rawLength = Math.max(minThumbLength, trackLength * (viewportLength / contentLength));
  const thumbLength = Math.min(trackLength, rawLength);
  const scrollableTrack = Math.max(0, trackLength - thumbLength);
  const fraction = Math.min(Math.max(origin / maxOffset, 0), 1);
  return {
    isScrollable: true,
    thumbStart: startInset + fraction * scrollableTrack,
    thumbLength,
  };
}

function targetScrollOriginForThumbStart({
  thumbStart,
  thumbLength,
  contentLength,
  viewportLength,
  startInset = SCROLLBAR_START_INSET,
  endInset = SCROLLBAR_END_INSET,
}) {
  const maxOffset = Math.max(0, contentLength - viewportLength);
  if (maxOffset <= 0) {
    return 0;
  }
  const trackLength = Math.max(0, viewportLength - startInset - endInset);
  const scrollableTrack = Math.max(1, trackLength - thumbLength);
  const clampedStart = Math.min(Math.max(thumbStart - startInset, 0), scrollableTrack);
  const fraction = Math.min(Math.max(clampedStart / scrollableTrack, 0), 1);
  return fraction * maxOffset;
}

function thumbStartForTrackClick({
  position,
  thumbLength,
  viewportLength,
  startInset = SCROLLBAR_START_INSET,
  endInset = SCROLLBAR_END_INSET,
}) {
  const trackLength = Math.max(0, viewportLength - startInset - endInset);
  const maxThumbStart = startInset + Math.max(0, trackLength - thumbLength);
  const centered = position - thumbLength / 2;
  return Math.min(Math.max(centered, startInset), maxThumbStart);
}

function clearScrollbarTimers(state) {
  if (state.hideTimerId !== null) {
    window.clearTimeout(state.hideTimerId);
    state.hideTimerId = null;
  }
  if (state.interactiveTimerId !== null) {
    window.clearTimeout(state.interactiveTimerId);
    state.interactiveTimerId = null;
  }
}

function hideScrollbarAxisImmediately(state) {
  clearScrollbarTimers(state);
  if (state.activePointerId !== null) {
    try {
      state.trackElement?.releasePointerCapture?.(state.activePointerId);
    } catch {
      // Ignore release errors when pointer capture has already ended.
    }
  }
  state.activePointerId = null;
  state.isDragging = false;
  state.isHovered = false;
  state.isVisible = false;
  state.isInteractive = false;
  state.trackElement?.classList.remove("is-visible", "is-interactive", "is-hovered", "is-dragging");
}

function scheduleScrollbarFade(state, delayMs) {
  if (state.hideTimerId !== null) {
    window.clearTimeout(state.hideTimerId);
    state.hideTimerId = null;
  }
  state.hideTimerId = window.setTimeout(() => {
    state.hideTimerId = null;
    if (state.isDragging || state.isHovered) {
      return;
    }
    state.isVisible = false;
    state.trackElement?.classList.remove("is-visible");
    if (state.interactiveTimerId !== null) {
      window.clearTimeout(state.interactiveTimerId);
    }
    state.interactiveTimerId = window.setTimeout(() => {
      state.interactiveTimerId = null;
      if (!state.isVisible && !state.isHovered && !state.isDragging) {
        state.isInteractive = false;
        state.trackElement?.classList.remove("is-interactive");
      }
    }, SCROLLBAR_FADE_OUT_MS);
  }, delayMs);
}

function showScrollbarAxis(state) {
  if (!isImmersiveMode || !state.metrics.isScrollable || !state.trackElement) {
    return;
  }
  clearScrollbarTimers(state);
  state.isVisible = true;
  state.isInteractive = true;
  state.trackElement.classList.add("is-visible", "is-interactive");
  if (!state.isHovered && !state.isDragging) {
    scheduleScrollbarFade(state, SCROLLBAR_IDLE_HIDE_DELAY_MS);
  }
}

function applyThumbDOM(state) {
  if (!state.thumbElement) {
    return;
  }
  if (!state.metrics.isScrollable) {
    if (state.axis === "vertical") {
      state.thumbElement.style.height = "0px";
    } else {
      state.thumbElement.style.width = "0px";
    }
    return;
  }
  if (state.axis === "vertical") {
    state.thumbElement.style.top = `${state.metrics.thumbStart.toFixed(2)}px`;
    state.thumbElement.style.height = `${state.metrics.thumbLength.toFixed(2)}px`;
  } else {
    state.thumbElement.style.left = `${state.metrics.thumbStart.toFixed(2)}px`;
    state.thumbElement.style.width = `${state.metrics.thumbLength.toFixed(2)}px`;
  }
}

function syncImmersiveScrollbars({ allowFlash = false } = {}) {
  const verticalState = scrollbarAxisStates.vertical;
  const horizontalState = scrollbarAxisStates.horizontal;
  if (!isImmersiveMode) {
    hideScrollbarAxisImmediately(verticalState);
    hideScrollbarAxisImmediately(horizontalState);
    return;
  }

  const clientWidth = container.clientWidth;
  const clientHeight = container.clientHeight;
  const scrollWidth = container.scrollWidth;
  const scrollHeight = container.scrollHeight;
  const scrollLeft = container.scrollLeft;
  const scrollTop = container.scrollTop;

  const canScrollVertical = (scrollHeight - clientHeight) > 1;
  const canScrollHorizontal = (scrollWidth - clientWidth) > 1;
  const verticalEndInset = canScrollHorizontal ? SCROLLBAR_CORNER_INSET : SCROLLBAR_END_INSET;
  const horizontalEndInset = canScrollVertical ? SCROLLBAR_CORNER_INSET : SCROLLBAR_END_INSET;

  verticalState.endInset = verticalEndInset;
  horizontalState.endInset = horizontalEndInset;

  verticalState.metrics = computeScrollbarThumbMetrics({
    contentLength: scrollHeight,
    viewportLength: clientHeight,
    origin: scrollTop,
    startInset: SCROLLBAR_START_INSET,
    endInset: verticalEndInset,
  });
  horizontalState.metrics = computeScrollbarThumbMetrics({
    contentLength: scrollWidth,
    viewportLength: clientWidth,
    origin: scrollLeft,
    startInset: SCROLLBAR_START_INSET,
    endInset: horizontalEndInset,
  });

  applyThumbDOM(verticalState);
  applyThumbDOM(horizontalState);

  const didViewportOrContentChange = Math.abs(clientWidth - lastClientWidth) > 0.5
    || Math.abs(clientHeight - lastClientHeight) > 0.5
    || Math.abs(scrollWidth - lastScrollWidth) > 0.5
    || Math.abs(scrollHeight - lastScrollHeight) > 0.5;
  const anyDragging = verticalState.isDragging || horizontalState.isDragging;

  let activeAxes = { vertical: false, horizontal: false };
  if (
    scrollbarGeometrySeeded
    && allowFlash
    && !suppressingScrollbarFlash
    && !applyingSwiftScale
    && !didViewportOrContentChange
    && !anyDragging
  ) {
    activeAxes = detectActiveScrollbarAxes({
      deltaX: scrollLeft - lastScrollLeft,
      deltaY: scrollTop - lastScrollTop,
      canScrollVertical: verticalState.metrics.isScrollable,
      canScrollHorizontal: horizontalState.metrics.isScrollable,
    });
  }

  scrollbarGeometrySeeded = true;
  lastScrollLeft = scrollLeft;
  lastScrollTop = scrollTop;
  lastClientWidth = clientWidth;
  lastClientHeight = clientHeight;
  lastScrollWidth = scrollWidth;
  lastScrollHeight = scrollHeight;

  if (!verticalState.metrics.isScrollable) {
    hideScrollbarAxisImmediately(verticalState);
  } else if (activeAxes.vertical || verticalState.isHovered || verticalState.isDragging) {
    showScrollbarAxis(verticalState);
  }

  if (!horizontalState.metrics.isScrollable) {
    hideScrollbarAxisImmediately(horizontalState);
  } else if (activeAxes.horizontal || horizontalState.isHovered || horizontalState.isDragging) {
    showScrollbarAxis(horizontalState);
  }
}

function flashScrollbarAxesFromDelta(deltaX, deltaY) {
  if (!isImmersiveMode || suppressingScrollbarFlash || applyingSwiftScale) {
    return;
  }
  if (scrollbarAxisStates.vertical.isDragging || scrollbarAxisStates.horizontal.isDragging) {
    return;
  }
  const activeAxes = detectActiveScrollbarAxes({
    deltaX,
    deltaY,
    canScrollVertical: scrollbarAxisStates.vertical.metrics.isScrollable,
    canScrollHorizontal: scrollbarAxisStates.horizontal.metrics.isScrollable,
  });
  if (activeAxes.vertical) {
    showScrollbarAxis(scrollbarAxisStates.vertical);
  }
  if (activeAxes.horizontal) {
    showScrollbarAxis(scrollbarAxisStates.horizontal);
  }
}

function normalizedWheelDeltas(event) {
  let factorX = 1;
  let factorY = 1;
  if (event.deltaMode === WheelEvent.DOM_DELTA_LINE) {
    factorX = 16;
    factorY = 16;
  } else if (event.deltaMode === WheelEvent.DOM_DELTA_PAGE) {
    factorX = container.clientWidth || 600;
    factorY = container.clientHeight || 800;
  }
  let deltaX = event.deltaX * factorX;
  let deltaY = event.deltaY * factorY;
  if (event.shiftKey && Math.abs(deltaX) < 0.01) {
    deltaX = deltaY;
    deltaY = 0;
  }
  return { deltaX, deltaY };
}

function applyScrollFromThumbStart(state, proposedThumbStart) {
  if (state.axis === "vertical") {
    container.scrollTop = targetScrollOriginForThumbStart({
      thumbStart: proposedThumbStart,
      thumbLength: state.metrics.thumbLength,
      contentLength: container.scrollHeight,
      viewportLength: container.clientHeight,
      startInset: SCROLLBAR_START_INSET,
      endInset: state.endInset,
    });
  } else {
    container.scrollLeft = targetScrollOriginForThumbStart({
      thumbStart: proposedThumbStart,
      thumbLength: state.metrics.thumbLength,
      contentLength: container.scrollWidth,
      viewportLength: container.clientWidth,
      startInset: SCROLLBAR_START_INSET,
      endInset: state.endInset,
    });
  }
  syncImmersiveScrollbars({ allowFlash: false });
}

function isClientPointInsideElement(element, clientX, clientY) {
  if (!element || !Number.isFinite(clientX) || !Number.isFinite(clientY)) {
    return false;
  }
  const rect = element.getBoundingClientRect();
  return clientX >= rect.left && clientX <= rect.right && clientY >= rect.top && clientY <= rect.bottom;
}

function finishScrollbarDrag(state, event) {
  if (!state.isDragging) {
    return;
  }
  if (state.activePointerId !== null) {
    try {
      state.trackElement?.releasePointerCapture?.(state.activePointerId);
    } catch {
      // Ignore release errors when pointer capture has already ended.
    }
  }
  state.activePointerId = null;
  state.isDragging = false;
  state.trackElement?.classList.remove("is-dragging");

  const stillInside = Boolean(
    event
    && event.type !== "pointercancel"
    && event.type !== "blur"
    && isClientPointInsideElement(state.trackElement, event.clientX, event.clientY)
  );
  state.isHovered = stillInside;
  state.trackElement?.classList.toggle("is-hovered", stillInside);

  if (stillInside) {
    showScrollbarAxis(state);
  } else if (state.isVisible) {
    scheduleScrollbarFade(state, SCROLLBAR_DRAG_END_HIDE_DELAY_MS);
  }
}

function setupImmersiveScrollbarInteractions(state) {
  const track = state.trackElement;
  if (!track) {
    return;
  }

  track.addEventListener("pointerenter", () => {
    if (!isImmersiveMode || !state.metrics.isScrollable || !state.isInteractive) {
      return;
    }
    state.isHovered = true;
    track.classList.add("is-hovered");
    showScrollbarAxis(state);
  });

  track.addEventListener("pointerleave", () => {
    if (state.isDragging) {
      return;
    }
    state.isHovered = false;
    track.classList.remove("is-hovered");
    if (state.isVisible) {
      scheduleScrollbarFade(state, SCROLLBAR_HOVER_EXIT_HIDE_DELAY_MS);
    }
  });

  track.addEventListener("pointerdown", event => {
    if (event.button !== 0 || event.ctrlKey || !isImmersiveMode || !state.metrics.isScrollable || !state.isInteractive) {
      return;
    }
    event.preventDefault();
    event.stopPropagation();

    const rect = track.getBoundingClientRect();
    const coord = state.axis === "vertical" ? (event.clientY - rect.top) : (event.clientX - rect.left);
    const thumbHitStart = state.metrics.thumbStart - 4;
    const thumbHitEnd = state.metrics.thumbStart + state.metrics.thumbLength + 4;

    state.isDragging = true;
    state.isHovered = true;
    state.activePointerId = event.pointerId;
    track.classList.add("is-dragging", "is-hovered");
    showScrollbarAxis(state);

    try {
      track.setPointerCapture?.(event.pointerId);
    } catch {
      // Ignore if pointer capture is unsupported for synthetic events.
    }

    if (coord >= thumbHitStart && coord <= thumbHitEnd) {
      state.dragStartCoord = coord;
      state.dragStartThumbStart = state.metrics.thumbStart;
    } else {
      const viewportLength = state.axis === "vertical" ? container.clientHeight : container.clientWidth;
      const jumpedStart = thumbStartForTrackClick({
        position: coord,
        thumbLength: state.metrics.thumbLength,
        viewportLength,
        startInset: SCROLLBAR_START_INSET,
        endInset: state.endInset,
      });
      applyScrollFromThumbStart(state, jumpedStart);
      state.dragStartCoord = coord;
      state.dragStartThumbStart = jumpedStart;
    }
  });

  track.addEventListener(
    "wheel",
    event => {
      if (event.metaKey || event.ctrlKey) {
        event.preventDefault();
        const direction = event.deltaY < 0 ? 1 : -1;
        const factor = Math.pow(1.08, direction);
        setScaleAtPoint(currentRelativeScale() * factor, event.clientX, event.clientY);
        return;
      }
      event.preventDefault();
      const { deltaX, deltaY } = normalizedWheelDeltas(event);
      container.scrollLeft += deltaX;
      container.scrollTop += deltaY;
      flashScrollbarAxesFromDelta(deltaX, deltaY);
    },
    { passive: false }
  );
}

setupImmersiveScrollbarInteractions(scrollbarAxisStates.vertical);
setupImmersiveScrollbarInteractions(scrollbarAxisStates.horizontal);

window.paperReaderSetImmersiveMode = enabled => {
  const nextEnabled = Boolean(enabled);
  document.documentElement.classList.toggle(IMMERSIVE_CLASS, nextEnabled);
  if (isImmersiveMode === nextEnabled) {
    if (nextEnabled) {
      syncImmersiveScrollbars({ allowFlash: false });
    }
    return;
  }
  isImmersiveMode = nextEnabled;
  scrollbarGeometrySeeded = false;
  hideScrollbarAxisImmediately(scrollbarAxisStates.vertical);
  hideScrollbarAxisImmediately(scrollbarAxisStates.horizontal);
  if (nextEnabled) {
    syncImmersiveScrollbars({ allowFlash: false });
  }
};

window.paperReaderApplyTheme = theme => {
  applyPaperTheme(theme, { rerender: true });
};

window.paperReaderSetScale = setScale;
window.paperReaderSetScaleAtPoint = setScaleAtPoint;
window.paperReaderGoToPage = pageIndex => {
  pdfViewer.currentPageNumber = Math.max(1, Math.min(pdfDocument?.numPages ?? 1, pageIndex + 1));
};

// Swift 只下发变更页，空数组表示移除该页的最后一条高亮。
window.paperReaderSetAnnotations = pages => {
  for (const [key, annotations] of Object.entries(pages)) {
    const index = Number(key);
    if (!Number.isInteger(index) || index < 0 || !Array.isArray(annotations)) {
      continue;
    }
    if (annotations.length) {
      annotationsByPage.set(index, annotations);
    } else {
      annotationsByPage.delete(index);
    }
    const pageView = pdfViewer.getPageView(index);
    if (pageView?.div?.hasAttribute("data-loaded")) {
      renderPageAnnotationOverlay(pageView);
    }
  }
};

window.paperReaderClearSelection = () => {
  clearPendingSelectionTimers();
  document.getSelection()?.removeAllRanges();
};

window.paperReaderFind = (query, findPrevious = false, isNavigation = false) => {
  const trimmed = String(query ?? "").trim();
  if (!trimmed) {
    lastFindQuery = "";
    eventBus.dispatch("find", {
      source: window,
      type: "",
      query: "",
      caseSensitive: false,
      entireWord: false,
      highlightAll: false,
      findPrevious: false,
    });
    postMessage("findState", { current: 0, total: 0 });
    return;
  }
  const type = isNavigation && trimmed === lastFindQuery ? "again" : "";
  lastFindQuery = trimmed;
  eventBus.dispatch("find", {
    source: window,
    type,
    query: trimmed,
    caseSensitive: false,
    entireWord: false,
    highlightAll: true,
    findPrevious: Boolean(findPrevious),
  });
};

function isOversizedHighlightRect(rect) {
  if (
    !rect
    || !Number.isFinite(rect.x)
    || !Number.isFinite(rect.y)
    || !Number.isFinite(rect.width)
    || !Number.isFinite(rect.height)
  ) {
    return true;
  }
  if (rect.width <= 0.0005 || rect.height <= 0.0005) {
    return true;
  }
  return (rect.width > 0.65 && rect.height > 0.45) || (rect.width * rect.height) > 0.35;
}

function unionNormalizedRect(lhs, rhs) {
  const x = Math.min(lhs.x, rhs.x);
  const y = Math.min(lhs.y, rhs.y);
  const maxX = Math.max(lhs.x + lhs.width, rhs.x + rhs.width);
  const maxY = Math.max(lhs.y + lhs.height, rhs.y + rhs.height);
  return { x, y, width: maxX - x, height: maxY - y };
}

function canMergeSameLineHighlight(lhs, rhs) {
  const minHeight = Math.min(lhs.height, rhs.height);
  const maxHeight = Math.max(lhs.height, rhs.height);
  if (minHeight <= 0 || maxHeight > minHeight * 1.85) {
    return false;
  }
  const verticalOverlap = Math.min(lhs.y + lhs.height, rhs.y + rhs.height) - Math.max(lhs.y, rhs.y);
  if (verticalOverlap < minHeight * 0.55) {
    return false;
  }
  const horizontalGap = Math.max(lhs.x, rhs.x) - Math.min(lhs.x + lhs.width, rhs.x + rhs.width);
  if (horizontalGap > 0.015) {
    return false;
  }
  return !isOversizedHighlightRect(unionNormalizedRect(lhs, rhs));
}

function mergeNormalizedHighlightRects(rects, maxCount = 256) {
  if (!Array.isArray(rects) || maxCount <= 0) {
    return [];
  }
  let working = rects.filter(rect => !isOversizedHighlightRect(rect));
  if (working.length === 0) {
    return [];
  }

  working.sort((lhs, rhs) => {
    const lhsMidY = lhs.y + lhs.height * 0.5;
    const rhsMidY = rhs.y + rhs.height * 0.5;
    const tolerance = Math.max(Math.min(lhs.height, rhs.height) * 0.35, 0.002);
    if (Math.abs(lhsMidY - rhsMidY) > tolerance) {
      return rhsMidY - lhsMidY;
    }
    if (lhs.x !== rhs.x) {
      return lhs.x - rhs.x;
    }
    return rhs.width - lhs.width;
  });

  let didMerge = true;
  while (didMerge) {
    didMerge = false;
    const nextPass = [];
    for (const candidate of working) {
      let mergedIndex = -1;
      for (let i = nextPass.length - 1; i >= 0; i -= 1) {
        if (canMergeSameLineHighlight(nextPass[i], candidate)) {
          mergedIndex = i;
          break;
        }
      }
      if (mergedIndex >= 0) {
        nextPass[mergedIndex] = unionNormalizedRect(nextPass[mergedIndex], candidate);
        didMerge = true;
      } else {
        nextPass.push(candidate);
      }
    }
    working = nextPass;
  }

  const deduplicated = [];
  for (const rect of working) {
    const duplicate = deduplicated.some(existing => (
      Math.abs(existing.x - rect.x) < 0.001
      && Math.abs(existing.y - rect.y) < 0.001
      && Math.abs(existing.width - rect.width) < 0.001
      && Math.abs(existing.height - rect.height) < 0.001
    ));
    if (!duplicate) {
      deduplicated.push(rect);
      if (deduplicated.length >= maxCount) {
        break;
      }
    }
  }
  return deduplicated;
}

function renderPageAnnotationOverlay(pageView) {
  const pageElement = pageView?.div ?? pageView;
  if (!pageElement?.dataset?.pageNumber) {
    return;
  }
  const pageIndex = Math.max(0, Number(pageElement.dataset.pageNumber) - 1);
  const matches = annotationsByPage.get(pageIndex);
  let layer = pageElement.querySelector(".pr-highlight-layer");
  if (!matches) {
    layer?.remove();
    return;
  }
  if (!layer) {
    layer = document.createElement("div");
    layer.className = "pr-highlight-layer";
    pageElement.appendChild(layer);
  }
  layer.innerHTML = "";

  for (const annotation of matches) {
    const cssColor = annotation.cssColor || "rgba(250, 204, 56, 0.34)";
    for (const rect of annotation.rects) {
      if (isOversizedHighlightRect(rect)) {
        continue;
      }
      const div = document.createElement("div");
      div.className = "pr-highlight-rect";
      div.style.backgroundColor = cssColor;
      div.style.left = `${(rect.x * 100).toFixed(3)}%`;
      div.style.bottom = `${(rect.y * 100).toFixed(3)}%`;
      div.style.width = `${(rect.width * 100).toFixed(3)}%`;
      div.style.height = `${(rect.height * 100).toFixed(3)}%`;
      layer.appendChild(div);
    }
  }
}

async function resolveOutlineItems(rawItems, level) {
  if (!Array.isArray(rawItems) || level > 5) {
    return [];
  }
  const resolved = [];
  for (const item of rawItems) {
    const title = String(item?.title ?? "").trim();
    let pageIndex = 0;
    try {
      let dest = item?.dest;
      if (typeof dest === "string") {
        dest = await pdfDocument.getDestination(dest);
      }
      if (Array.isArray(dest) && dest[0]) {
        const idx = await pdfDocument.getPageIndex(dest[0]);
        if (Number.isFinite(idx) && idx >= 0) {
          pageIndex = idx;
        }
      }
    } catch {
      // Ignore unresolvable destination and fall back to page 0.
    }
    const children = await resolveOutlineItems(item?.items, level + 1);
    if (title) {
      resolved.push({
        id: `${level}-${pageIndex}-${resolved.length}-${title.slice(0, 24)}`,
        title,
        pageIndex,
        level,
        children,
      });
    }
  }
  return resolved;
}

async function publishOutline() {
  if (!pdfDocument) {
    return;
  }
  try {
    const rawOutline = await pdfDocument.getOutline();
    const items = rawOutline ? await resolveOutlineItems(rawOutline, 0) : [];
    postMessage("outline", { items });
  } catch (error) {
    console.warn("Unable to read PDF outline.", error);
    postMessage("outline", { items: [] });
  }
}

eventBus.on("updatefindmatchescount", ({ matchesCount }) => {
  const total = Number(matchesCount?.total ?? 0);
  const currentOneBased = Number(matchesCount?.current ?? 0);
  postMessage("findState", {
    current: total > 0 && currentOneBased > 0 ? currentOneBased - 1 : 0,
    total,
  });
});

eventBus.on("updatefindcontrolstate", ({ matchesCount, state }) => {
  if (!matchesCount || state === FindState.PENDING) {
    return;
  }
  const total = Number(matchesCount.total ?? 0);
  const currentOneBased = Number(matchesCount.current ?? 0);
  postMessage("findState", {
    current: total > 0 && currentOneBased > 0 ? currentOneBased - 1 : 0,
    total,
  });
});

eventBus.on("pagesinit", () => {
  const initialZoomScale = initialZoomScaleFromLocation();
  pdfViewer.currentScaleValue = DEFAULT_SCALE;

  pdfViewer.currentPageNumber = Math.max(
    1,
    Math.min(pdfDocument?.numPages ?? 1, initialPageIndexFromLocation() + 1)
  );

  window.requestAnimationFrame(() => {
    pageWidthScale = Number.isFinite(pdfViewer.currentScale) ? pdfViewer.currentScale : 1;
    hideStatus();
    if (Math.abs(initialZoomScale - 1) > 0.001) {
      setScale(initialZoomScale);
    } else {
      syncImmersiveScrollbars({ allowFlash: false });
    }
    reportState();
  });
});

eventBus.on("pagesloaded", () => {
  syncImmersiveScrollbars({ allowFlash: false });
});

eventBus.on("pagechanging", ({ pageNumber }) => {
  postMessage("pageChanged", {
    currentPage: Math.max(0, pageNumber - 1),
    pageCount: pdfDocument?.numPages ?? 0,
  });
});

eventBus.on("scalechanging", ({ scale }) => {
  syncImmersiveScrollbars({ allowFlash: false });
  if (applyingSwiftScale) {
    return;
  }
  postMessage("scaleChanged", {
    zoomScale: currentRelativeScale(),
  });
});

eventBus.on("pagerendered", ({ source }) => {
  window.requestAnimationFrame(() => {
    updateScannedDarkPageClass(source);
    renderPageAnnotationOverlay(source);
  });
});

container.addEventListener(
  "wheel",
  event => {
    if (!event.metaKey && !event.ctrlKey) {
      if (isImmersiveMode) {
        const { deltaX, deltaY } = normalizedWheelDeltas(event);
        flashScrollbarAxesFromDelta(deltaX, deltaY);
      }
      return;
    }

    event.preventDefault();
    const direction = event.deltaY < 0 ? 1 : -1;
    const factor = Math.pow(1.08, direction);
    setScaleAtPoint(currentRelativeScale() * factor, event.clientX, event.clientY);
  },
  { passive: false }
);

function pageIndexFromSelectionNode(node) {
  if (!node) {
    return null;
  }
  let element = node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement;
  const pageElement = element?.closest?.(".page[data-page-number]");
  const pageNumber = Number(pageElement?.dataset?.pageNumber);
  return Number.isFinite(pageNumber) ? Math.max(0, pageNumber - 1) : null;
}

function selectionPageRange(selection) {
  if (!selection || selection.rangeCount === 0) {
    return {};
  }

  const pages = [];
  for (let index = 0; index < selection.rangeCount; index += 1) {
    const range = selection.getRangeAt(index);
    const startPage = pageIndexFromSelectionNode(range.startContainer);
    const endPage = pageIndexFromSelectionNode(range.endContainer);
    const commonPage = pageIndexFromSelectionNode(range.commonAncestorContainer);
    for (const page of [startPage, endPage, commonPage]) {
      if (page !== null) {
        pages.push(page);
      }
    }
  }

  if (pages.length === 0) {
    return {};
  }
  return {
    pageStart: Math.min(...pages),
    pageEnd: Math.max(...pages),
  };
}

function collectSelectionTextClientRects(selection, scopeElement) {
  if (!selection || selection.rangeCount === 0 || !scopeElement) {
    return [];
  }

  const rects = [];
  const subRange = document.createRange();

  for (let index = 0; index < selection.rangeCount; index += 1) {
    const range = selection.getRangeAt(index);
    const walker = document.createTreeWalker(
      scopeElement,
      NodeFilter.SHOW_TEXT,
      {
        acceptNode(node) {
          if (!node.nodeValue || node.nodeValue.length === 0) {
            return NodeFilter.FILTER_REJECT;
          }
          const parent = node.parentElement;
          if (!parent || !parent.closest(".textLayer")) {
            return NodeFilter.FILTER_REJECT;
          }
          if (parent.closest('.endOfContent, [role="img"]')) {
            return NodeFilter.FILTER_REJECT;
          }
          return NodeFilter.FILTER_ACCEPT;
        },
      }
    );

    let textNode = walker.nextNode();
    while (textNode) {
      try {
        if (range.intersectsNode(textNode)) {
          const startOffset = textNode === range.startContainer ? range.startOffset : 0;
          const endOffset = textNode === range.endContainer ? range.endOffset : textNode.length;
          if (startOffset < endOffset) {
            if (range.comparePoint(textNode, startOffset) === 0 && range.comparePoint(textNode, endOffset) === 0) {
              subRange.setStart(textNode, startOffset);
              subRange.setEnd(textNode, endOffset);
              if (subRange.toString().trim().length > 0) {
                for (const rect of subRange.getClientRects()) {
                  if (rect.width > 1 && rect.height > 1) {
                    rects.push(rect);
                  }
                }
              }
            }
          }
        }
      } catch {
        // Ignore detached or cross-root nodes.
      }
      textNode = walker.nextNode();
    }
  }

  return rects;
}

function selectionAnchorRect(selection) {
  const rects = collectSelectionTextClientRects(selection, viewerElement);
  if (rects.length === 0) {
    return {};
  }

  const left = Math.min(...rects.map((rect) => rect.left));
  const top = Math.min(...rects.map((rect) => rect.top));
  const right = Math.max(...rects.map((rect) => rect.right));
  const bottom = Math.max(...rects.map((rect) => rect.bottom));
  return {
    anchorX: left,
    anchorY: top,
    anchorWidth: right - left,
    anchorHeight: bottom - top,
  };
}

function elementFromEventTarget(target) {
  return target?.nodeType === Node.ELEMENT_NODE ? target : target?.parentElement;
}

function isTextLayerTextElement(element) {
  return Boolean(element?.closest?.(".textLayer span"));
}

function isAnnotationLinkElement(element) {
  return Boolean(element?.closest?.(".annotationLayer a, a[href]"));
}

function canStartSelectionAt(event) {
  const targetElement = elementFromEventTarget(event.target);
  if (isTextLayerTextElement(targetElement) || isAnnotationLinkElement(targetElement)) {
    return true;
  }

  return document
    .elementsFromPoint(event.clientX, event.clientY)
    .some(element => isTextLayerTextElement(element) || isAnnotationLinkElement(element));
}

function releaseSelectionSuppressionSoon() {
  window.setTimeout(() => {
    suppressSelectionUntilPointerUp = false;
  }, 0);
}

function isPointInNormalizedRect(rect, nx, ny, padding = 0.005) {
  return (
    nx >= rect.x - padding
    && nx <= rect.x + rect.width + padding
    && ny >= rect.y - padding
    && ny <= rect.y + rect.height + padding
  );
}

function hitTestAnnotationAtPoint(clientX, clientY) {
  const elements = document.elementsFromPoint(clientX, clientY);
  const pageElement = elements.find(el => el?.matches?.(".page[data-page-number]"));
  if (!pageElement) {
    return null;
  }
  const pageNumber = Number(pageElement.dataset.pageNumber);
  if (!Number.isFinite(pageNumber) || pageNumber < 1) {
    return null;
  }
  const pageIndex = pageNumber - 1;
  const pageBox = pageElement.getBoundingClientRect();
  if (!pageBox || pageBox.width <= 0 || pageBox.height <= 0) {
    return null;
  }

  const nx = (clientX - pageBox.left) / pageBox.width;
  const ny = 1 - (clientY - pageBox.top) / pageBox.height;

  let bestHit = null;
  let bestArea = Infinity;

  for (const annotation of annotationsByPage.get(pageIndex) ?? []) {
    if (!annotation?.id || !Array.isArray(annotation.rects)) {
      continue;
    }
    const validRects = annotation.rects.filter(rect => !isOversizedHighlightRect(rect));
    if (validRects.length === 0) {
      continue;
    }
    if (!validRects.some(rect => isPointInNormalizedRect(rect, nx, ny, 0.005))) {
      continue;
    }
    const totalArea = validRects.reduce((sum, rect) => sum + rect.width * rect.height, 0);
    if (totalArea < bestArea) {
      bestArea = totalArea;
      bestHit = { annotation, validRects };
    }
  }

  if (!bestHit) {
    return null;
  }

  let minLeft = Infinity;
  let minTop = Infinity;
  let maxRight = -Infinity;
  let maxBottom = -Infinity;
  for (const rect of bestHit.validRects) {
    const left = pageBox.left + rect.x * pageBox.width;
    const right = left + rect.width * pageBox.width;
    const bottom = pageBox.top + (1 - rect.y) * pageBox.height;
    const top = bottom - rect.height * pageBox.height;
    minLeft = Math.min(minLeft, left);
    minTop = Math.min(minTop, top);
    maxRight = Math.max(maxRight, right);
    maxBottom = Math.max(maxBottom, bottom);
  }

  return {
    annotationID: bestHit.annotation.id,
    anchorX: minLeft,
    anchorY: minTop,
    anchorWidth: Math.max(1, maxRight - minLeft),
    anchorHeight: Math.max(1, maxBottom - minTop),
  };
}

function selectionNormalizedRects(selection, primaryPageIndex) {
  if (!selection || selection.rangeCount === 0 || primaryPageIndex === null || primaryPageIndex === undefined) {
    return [];
  }
  const pageElement = viewerElement.querySelector(`.page[data-page-number="${primaryPageIndex + 1}"]`);
  if (!pageElement) {
    return [];
  }
  const pageBox = pageElement.getBoundingClientRect();
  if (!pageBox || pageBox.width <= 0 || pageBox.height <= 0) {
    return [];
  }

  const scopeElement = pageElement.querySelector(".textLayer") ?? pageElement;
  const clientRects = collectSelectionTextClientRects(selection, scopeElement);
  const normalized = [];
  for (const rect of clientRects) {
    if (rect.right <= pageBox.left || rect.left >= pageBox.right || rect.bottom <= pageBox.top || rect.top >= pageBox.bottom) {
      continue;
    }
    const clampedLeft = Math.max(pageBox.left, Math.min(pageBox.right, rect.left));
    const clampedRight = Math.max(pageBox.left, Math.min(pageBox.right, rect.right));
    const clampedTop = Math.max(pageBox.top, Math.min(pageBox.bottom, rect.top));
    const clampedBottom = Math.max(pageBox.top, Math.min(pageBox.bottom, rect.bottom));

    const x = Math.max(0, Math.min(1, (clampedLeft - pageBox.left) / pageBox.width));
    const width = Math.max(0, Math.min(1 - x, (clampedRight - clampedLeft) / pageBox.width));
    const height = Math.max(0, Math.min(1, (clampedBottom - clampedTop) / pageBox.height));
    const y = Math.max(0, Math.min(1 - height, 1 - (clampedBottom - pageBox.top) / pageBox.height));
    const candidate = { x, y, width, height };
    if (!isOversizedHighlightRect(candidate)) {
      normalized.push(candidate);
    }
  }
  return mergeNormalizedHighlightRects(normalized);
}

function clearPendingSelectionTimers() {
  if (selectionDebounceID !== null) {
    window.clearTimeout(selectionDebounceID);
    selectionDebounceID = null;
  }
  if (selectionCommitFrameID !== null) {
    window.cancelAnimationFrame(selectionCommitFrameID);
    selectionCommitFrameID = null;
  }
}

function postSelectionChanged({ messageName = "selectionChanged", didChange } = {}) {
  const selection = document.getSelection();
  const rawText = (selection?.toString() ?? "").slice(0, MAX_SELECTION_TEXT_LENGTH);
  const hasText = rawText.trim().length > 0;
  const payload = {
    selectedText: hasText ? rawText : "",
    selectionRects: [],
  };
  if (hasText) {
    const pageRange = selectionPageRange(selection);
    const anchorRect = selectionAnchorRect(selection);
    const selectionRects = selectionNormalizedRects(selection, pageRange.pageStart);
    Object.assign(payload, {
      selectionRects,
      ...pageRange,
      ...anchorRect,
    });
  }
  if (typeof didChange === "boolean") {
    payload.didChange = didChange;
  }
  postMessage(messageName, payload);
}

function finishPointerSelection() {
  if (!isPointerSelecting) {
    return;
  }
  isPointerSelecting = false;
  const observedChange = hasSelectionChangeDuringPointer;
  const initialText = selectionTextAtPointerDown;
  hasSelectionChangeDuringPointer = false;
  clearPendingSelectionTimers();

  selectionCommitFrameID = window.requestAnimationFrame(() => {
    selectionCommitFrameID = null;
    if (isPointerSelecting) {
      return;
    }
    const currentText = document.getSelection()?.toString() ?? "";
    const didChange = observedChange || currentText !== initialText;
    postSelectionChanged({
      messageName: "selectionGestureEnded",
      didChange,
    });
  });
}

window.paperReaderFinishPointerSelection = finishPointerSelection;

function maybeHandleAnnotationClickOnRelease(event) {
  const downPoint = pointerDownPoint;
  pointerDownPoint = null;
  if (!downPoint || !container.contains(event.target)) {
    return;
  }
  const targetElement = elementFromEventTarget(event.target);
  if (isAnnotationLinkElement(targetElement)) {
    return;
  }
  const dx = event.clientX - downPoint.x;
  const dy = event.clientY - downPoint.y;
  if (Math.hypot(dx, dy) > 5) {
    return;
  }

  const upX = event.clientX;
  const upY = event.clientY;
  const releaseDetail = event.detail || 1;
  window.setTimeout(() => {
    const selected = (document.getSelection()?.toString() ?? "").trim();
    if (selected.length > 0) {
      return;
    }
    const hit = hitTestAnnotationAtPoint(upX, upY);
    if (hit) {
      annotationPopoverOpen = true;
      postMessage("annotationClicked", hit);
    } else if (annotationPopoverOpen) {
      annotationPopoverOpen = false;
      postMessage("annotationDismissed", {});
    } else if (downPoint.isBlank && downPoint.detail <= 1 && releaseDetail <= 1) {
      quickToggleMayBeOpen = true;
      postMessage("blankSpaceClicked", { x: upX, y: upY });
    }
  }, 0);
}

container.addEventListener(
  "pointerdown",
  event => {
    if (event.button !== 0 || event.ctrlKey) {
      return;
    }
    const existingSelectionText = (document.getSelection()?.toString() ?? "").trim();
    const isBlankDown = !canStartSelectionAt(event) && existingSelectionText.length === 0 && !annotationPopoverOpen;
    pointerDownPoint = {
      x: event.clientX,
      y: event.clientY,
      isBlank: isBlankDown,
      detail: event.detail || 1,
    };

    clearPendingSelectionTimers();
    suppressSelectionUntilPointerUp = !canStartSelectionAt(event);
    if (suppressSelectionUntilPointerUp) {
      isPointerSelecting = false;
      hasSelectionChangeDuringPointer = false;
      selectionTextAtPointerDown = "";
      document.getSelection()?.removeAllRanges();
      postMessage("selectionChanged", { selectedText: "" });
      event.preventDefault();
      return;
    }

    isPointerSelecting = true;
    hasSelectionChangeDuringPointer = false;
    selectionTextAtPointerDown = document.getSelection()?.toString() ?? "";
    postMessage("selectionGestureBegan", {});
  },
  { capture: true }
);

container.addEventListener(
  "scroll",
  () => {
    syncImmersiveScrollbars({ allowFlash: true });
    if (annotationPopoverOpen) {
      annotationPopoverOpen = false;
      postMessage("annotationDismissed", {});
    }
    if (quickToggleMayBeOpen) {
      quickToggleMayBeOpen = false;
      postMessage("viewportScrolled", {});
    }
  },
  { passive: true }
);

window.addEventListener(
  "pointerup",
  event => {
    finishScrollbarDrag(scrollbarAxisStates.vertical, event);
    finishScrollbarDrag(scrollbarAxisStates.horizontal, event);
    if (event.button !== 0) {
      return;
    }

    releaseSelectionSuppressionSoon();
    finishPointerSelection();
    maybeHandleAnnotationClickOnRelease(event);
  },
  true
);

window.addEventListener(
  "mouseup",
  event => {
    if (event.button !== 0) {
      return;
    }

    releaseSelectionSuppressionSoon();
    finishPointerSelection();
    maybeHandleAnnotationClickOnRelease(event);
  },
  true
);

window.addEventListener(
  "pointercancel",
  event => {
    finishScrollbarDrag(scrollbarAxisStates.vertical, event);
    finishScrollbarDrag(scrollbarAxisStates.horizontal, event);
    pointerDownPoint = null;
    releaseSelectionSuppressionSoon();
    finishPointerSelection();
  },
  true
);

window.addEventListener(
  "dragend",
  () => {
    pointerDownPoint = null;
    releaseSelectionSuppressionSoon();
    finishPointerSelection();
  },
  true
);

window.addEventListener(
  "pointermove",
  event => {
    for (const axisState of [scrollbarAxisStates.vertical, scrollbarAxisStates.horizontal]) {
      if (!axisState.isDragging) {
        continue;
      }
      if (axisState.activePointerId !== null && event.pointerId !== undefined && event.pointerId !== axisState.activePointerId) {
        continue;
      }
      const rect = axisState.trackElement.getBoundingClientRect();
      const coord = axisState.axis === "vertical" ? (event.clientY - rect.top) : (event.clientX - rect.left);
      applyScrollFromThumbStart(axisState, axisState.dragStartThumbStart + (coord - axisState.dragStartCoord));
    }
    if (isPointerSelecting && event.buttons === 0) {
      finishPointerSelection();
    }
  },
  true
);

window.addEventListener("blur", () => {
  finishScrollbarDrag(scrollbarAxisStates.vertical, { type: "blur" });
  finishScrollbarDrag(scrollbarAxisStates.horizontal, { type: "blur" });
  pointerDownPoint = null;
  suppressSelectionUntilPointerUp = false;
  finishPointerSelection();
});

window.addEventListener("resize", () => {
  syncImmersiveScrollbars({ allowFlash: false });
});

if (typeof ResizeObserver === "function") {
  const scrollbarResizeObserver = new ResizeObserver(() => {
    syncImmersiveScrollbars({ allowFlash: false });
  });
  scrollbarResizeObserver.observe(container);
  scrollbarResizeObserver.observe(viewerElement);
}

document.addEventListener("selectionchange", () => {
  if (suppressSelectionUntilPointerUp) {
    clearPendingSelectionTimers();
    document.getSelection()?.removeAllRanges();
    postMessage("selectionChanged", { selectedText: "" });
    return;
  }

  if (isPointerSelecting) {
    hasSelectionChangeDuringPointer = true;
    clearPendingSelectionTimers();
    return;
  }

  clearPendingSelectionTimers();
  selectionDebounceID = window.setTimeout(() => {
    selectionDebounceID = null;
    postSelectionChanged();
  }, SELECTION_DEBOUNCE_MS);
});

async function load() {
  try {
    await installMainThreadWorker();
    const url = pdfURLFromLocation();
    const pdfData = await readPDFData(url);
    setStatus("Rendering PDF...");
    const loadingTask = pdfjsLib.getDocument({
      data: new Uint8Array(pdfData),
      cMapUrl: "./cmaps/",
      cMapPacked: true,
      standardFontDataUrl: "./standard_fonts/",
      useSystemFonts: true,
      useWorkerFetch: false,
      disableRange: true,
      disableStream: true,
      isEvalSupported: false,
      enableXfa: true,
    });

    pdfDocument = await loadingTask.promise;
    pdfViewer.setDocument(pdfDocument);
    linkService.setDocument(pdfDocument, null);
    findController.setDocument(pdfDocument);
    publishOutline();
  } catch (error) {
    reportError(error);
  }
}

applyPaperTheme(window.__paperReaderInitialTheme ?? activePaperTheme, { rerender: false });
load();
