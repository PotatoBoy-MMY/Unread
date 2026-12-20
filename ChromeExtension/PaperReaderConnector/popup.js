/*
 * popup.js — 不读论文 Connector 弹窗交互与本机通信脚本
 *
 * 作用：连接 macOS 客户端本地 HTTP 服务，提取当前页面 PDF 论文元数据，提供 Zotero 风格的快速文件夹选择、记住上次保存文件夹及保存后即时改存文件夹。
 * 运行：由 popup.html 在 Chrome 扩展弹窗打开时加载执行。
 * 输入：当前激活标签页 DOM/URL 信息，以及本机服务 GET /connector/ping、GET /connector/folders 返回的层级目录与 lastFolderID。
 * 输出：向 POST /connector/savePaper 或 POST /connector/assignFolder 提交论文抓取及文件夹归属请求。
 * 注意事项：所有用户可见目录名与论文标题均通过 textContent 写入 DOM 防止 XSS；未点击保存前切换文件夹不会提前覆盖客户端默认目录记忆。
 */

const DEFAULT_CONNECTOR_PORT = 23192;
const PORT_STORAGE_KEY = "connectorPort";
const ROOT_FOLDER_LABEL = "全部论文";

function connectorBaseURL() {
  return `http://127.0.0.1:${connectorPort}`;
}

const statusEl = document.getElementById("status");
const portInputEl = document.getElementById("port-input");
const portApplyEl = document.getElementById("port-apply");
const messageEl = document.getElementById("message");
const saveButton = document.getElementById("save-button");
const previewEl = document.getElementById("paper-preview");
const titleEl = document.getElementById("paper-title");
const urlEl = document.getElementById("paper-url");
const folderSection = document.getElementById("folder-section");
const folderTrigger = document.getElementById("folder-trigger");
const folderTriggerLabel = document.getElementById("folder-trigger-label");
const folderPanel = document.getElementById("folder-panel");
const folderSearch = document.getElementById("folder-search");
const folderList = document.getElementById("folder-list");

let connectorPort = DEFAULT_CONNECTOR_PORT;
let currentCandidate = null;
let isConnected = false;
let folders = [];
let selectedFolderID = null;
let savedPaperID = null;
let savedFolderID = null;
let isPickerOpen = false;
let isBusy = false;
let connectionGeneration = 0;
let activeIndex = 0;
let visibleOptions = [];

document.addEventListener("DOMContentLoaded", async () => {
  await loadSavedPort();
  bindEvents();
  syncControls();
  await Promise.all([
    initializeConnector(),
    loadCurrentPageCandidate()
  ]);
});

function validatePort(value) {
  const text = String(value).trim();
  if (!/^[0-9]+$/.test(text)) return null;
  const num = Number(text);
  if (!Number.isInteger(num) || num < 1024 || num > 65535) {
    return null;
  }
  return num;
}

async function loadSavedPort() {
  try {
    if (typeof chrome !== "undefined" && chrome.storage?.local) {
      const stored = await chrome.storage.local.get(PORT_STORAGE_KEY);
      const valid = validatePort(stored?.[PORT_STORAGE_KEY]);
      if (valid !== null) {
        connectorPort = valid;
      }
    }
  } catch {
    connectorPort = DEFAULT_CONNECTOR_PORT;
  }
  if (portInputEl) {
    portInputEl.value = String(connectorPort);
  }
}

async function applyPortFromInput() {
  if (isBusy) return;
  const valid = validatePort(portInputEl?.value);
  if (valid === null) {
    setMessage("端口必须是 1024-65535 整数。", true);
    if (portInputEl) {
      portInputEl.value = String(connectorPort);
    }
    return;
  }
  if (connectorPort !== valid) {
    savedPaperID = null;
    savedFolderID = null;
    selectedFolderID = null;
    saveButton.textContent = "保存论文";
  }
  connectorPort = valid;
  portInputEl.value = String(valid);
  setMessage("");
  const connecting = initializeConnector();
  try {
    if (typeof chrome !== "undefined" && chrome.storage?.local) {
      await chrome.storage.local.set({ [PORT_STORAGE_KEY]: valid });
    }
  } catch {
    // 即使持久化失败仍按当前端口尝试重连
  }
  await connecting;
}

function bindEvents() {
  portApplyEl?.addEventListener("click", () => {
    void applyPortFromInput();
  });

  portInputEl?.addEventListener("keydown", (event) => {
    if (event.key === "Enter" && !event.isComposing && event.keyCode !== 229) {
      event.preventDefault();
      void applyPortFromInput();
    }
  });
  folderTrigger.addEventListener("click", () => {
    if (!isConnected || isBusy) {
      return;
    }
    if (isPickerOpen) {
      closePicker();
    } else {
      openPicker();
    }
  });

  folderSearch.addEventListener("input", () => {
    renderFolderList();
  });

  folderSearch.addEventListener("keydown", (event) => {
    if (!isPickerOpen || event.isComposing || event.keyCode === 229) {
      return;
    }

    if (event.key === "ArrowDown") {
      event.preventDefault();
      if (visibleOptions.length > 0) {
        activeIndex = Math.min(visibleOptions.length - 1, activeIndex + 1);
        updateActiveOptionUI({ scrollIntoView: true });
      }
      return;
    }

    if (event.key === "ArrowUp") {
      event.preventDefault();
      if (visibleOptions.length > 0) {
        activeIndex = Math.max(0, activeIndex - 1);
        updateActiveOptionUI({ scrollIntoView: true });
      }
      return;
    }

    if (event.key === "Enter") {
      event.preventDefault();
      const target = visibleOptions[activeIndex];
      if (target) {
        void handleFolderSelect(target.id);
      }
      return;
    }

    if (event.key === "Escape") {
      event.preventDefault();
      closePicker({ restoreFocus: true });
    }
  });

  document.addEventListener("click", (event) => {
    if (isPickerOpen && !folderSection.contains(event.target)) {
      closePicker();
    }
  });

  document.addEventListener("keydown", (event) => {
    if (event.defaultPrevented || event.isComposing || event.keyCode === 229) return;
    if (event.key === "Escape" && isPickerOpen) {
      event.preventDefault();
      closePicker({ restoreFocus: true });
      return;
    }

    if (
      event.key === "Enter" &&
      !isPickerOpen &&
      !saveButton.disabled &&
      (event.target === document.body || event.target === document.documentElement || event.target === document)
    ) {
      event.preventDefault();
      saveButton.click();
    }
  });

  saveButton.addEventListener("click", async () => {
    if (!currentCandidate?.pdfURL || isBusy || savedPaperID || !isConnected) {
      if (!currentCandidate?.pdfURL) {
        setMessage("未找到 PDF 链接。", true);
      }
      return;
    }

    isBusy = true;
    closePicker();
    syncControls();
    setMessage("正在保存...");

    try {
      const response = await fetch(`${connectorBaseURL()}/connector/savePaper`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json"
        },
        body: JSON.stringify({
          ...currentCandidate,
          folderID: selectedFolderID
        })
      });
      const result = (await response.json().catch(() => null)) ?? {};

      if (!response.ok || result.ok !== true || !normalizeFolderID(result.paperID)) {
        if (response.status === 404) {
          await loadFolders({ applyDefault: false });
        }
        throw new Error(result.error || (response.ok ? "未确认保存结果，请检查本机论文库。" : `保存失败：${response.status}`));
      }

      savedPaperID = normalizeFolderID(result.paperID);
      savedFolderID = normalizeFolderID(result.folderID !== undefined ? result.folderID : selectedFolderID);
      selectedFolderID = savedFolderID;

      if (typeof result.title === "string" && result.title.trim()) {
        titleEl.textContent = result.title.trim();
      }
      saveButton.textContent = "已保存";
      renderFolderTrigger();
      setMessage(
        `已保存到「${folderDisplayName(savedFolderID)}」：${result.title || currentCandidate.title || "论文"}`
      );
    } catch (error) {
      setMessage(error.message || "保存失败。", true);
    } finally {
      isBusy = false;
      syncControls();
    }
  });
}

async function initializeConnector() {
  const generation = ++connectionGeneration;
  const baseURL = connectorBaseURL();
  isConnected = false;
  closePicker();
  syncControls();
  statusEl.textContent = "正在连接本机服务...";
  try {
    const response = await fetch(`${baseURL}/connector/ping`);
    const ping = await response.json().catch(() => ({}));
    if (generation !== connectionGeneration) return;
    if (!response.ok || ping?.ok !== true) {
      throw new Error("服务未就绪");
    }
    if (!await loadFolders({ applyDefault: !savedPaperID, generation, legacy: !(ping.apiVersion >= 2) })) return;
    if (generation !== connectionGeneration) return;
    isConnected = true;
    statusEl.textContent = `本机服务已连接 (:${connectorPort})`;
    renderFolderTrigger();
  } catch {
    if (generation !== connectionGeneration) return;
    isConnected = false;
    folders = [];
    selectedFolderID = null;
    statusEl.textContent = "请先打开不读论文";
    renderFolderTrigger();
  } finally {
    if (generation === connectionGeneration) syncControls();
  }
}

async function loadFolders({ applyDefault, generation = connectionGeneration, legacy = false }) {
  try {
    const response = await fetch(`${connectorBaseURL()}/connector/folders`);
    if (generation !== connectionGeneration) return;
    if (response.status === 404 && legacy) {
      folders = [];
      if (applyDefault) {
        selectedFolderID = null;
      }
      renderFolderTrigger();
      if (isPickerOpen) {
        renderFolderList();
      }
      return true;
    }

    const result = await response.json().catch(() => ({}));
    if (generation !== connectionGeneration) return;
    if (!response.ok || result?.ok !== true || !Array.isArray(result.folders) ||
        result.folders.some(folder => !normalizeFolderID(folder?.id) || typeof folder.name !== "string")) {
      throw new Error("文件夹列表不可用");
    }

    folders = result.folders;
    const lastFolderID = normalizeFolderID(result.lastFolderID);

    if (applyDefault) {
      selectedFolderID = lastFolderID && hasFolder(lastFolderID) ? lastFolderID : null;
    } else if (selectedFolderID && !hasFolder(selectedFolderID)) {
      selectedFolderID = null;
    }

    renderFolderTrigger();
    if (isPickerOpen) {
      renderFolderList();
    }
    return true;
  } catch {
    if (generation !== connectionGeneration) return;
    isConnected = false;
    folders = [];
    closePicker();
    statusEl.textContent = "文件夹加载失败，请重新连接";
    renderFolderTrigger();
    syncControls();
    return false;
  }
}

function syncControls() {
  portApplyEl.disabled = isBusy;
  portInputEl.disabled = isBusy;
  folderTrigger.disabled = !isConnected || isBusy;
  saveButton.disabled = isBusy || Boolean(savedPaperID) || !isConnected || !currentCandidate?.pdfURL;
}

function renderFolderTrigger() {
  if (!isConnected) {
    folderTriggerLabel.textContent = "未连接";
    folderTrigger.title = "";
    return;
  }

  const folder = folders.find((item) => item.id === selectedFolderID);
  const label = folder ? folder.name : ROOT_FOLDER_LABEL;
  folderTriggerLabel.textContent = label;
  folderTrigger.title = folder?.path || label;
}

function openPicker() {
  isPickerOpen = true;
  folderPanel.hidden = false;
  folderTrigger.setAttribute("aria-expanded", "true");
  folderSearch.value = "";
  renderFolderList();
  folderSearch.focus();
}

function closePicker({ restoreFocus = false } = {}) {
  if (!isPickerOpen) {
    return;
  }
  isPickerOpen = false;
  folderPanel.hidden = true;
  folderTrigger.setAttribute("aria-expanded", "false");
  if (restoreFocus) {
    folderTrigger.focus();
  }
}

function getVisibleOptions(query) {
  const trimmed = String(query || "").trim().toLowerCase();
  const rootOption = {
    id: null,
    name: ROOT_FOLDER_LABEL,
    depth: 0,
    path: ROOT_FOLDER_LABEL,
    isRoot: true
  };

  if (!trimmed) {
    return [
      rootOption,
      ...folders.map((folder) => ({
        id: folder.id,
        name: folder.name,
        depth: Number(folder.depth || 0),
        path: folder.path || folder.name,
        isRoot: false
      }))
    ];
  }

  const results = [];
  if (
    ROOT_FOLDER_LABEL.toLowerCase().includes(trimmed) ||
    "all".includes(trimmed) ||
    "root".includes(trimmed)
  ) {
    results.push(rootOption);
  }

  for (const folder of folders) {
    const name = String(folder.name || "");
    const path = String(folder.path || name);
    if (name.toLowerCase().includes(trimmed) || path.toLowerCase().includes(trimmed)) {
      results.push({
        id: folder.id,
        name,
        depth: Number(folder.depth || 0),
        path,
        isRoot: false
      });
    }
  }

  return results;
}

function renderFolderList() {
  const query = folderSearch.value;
  const isSearching = Boolean(query.trim());
  visibleOptions = getVisibleOptions(query);

  folderList.textContent = "";

  if (visibleOptions.length === 0) {
    activeIndex = -1;
    const empty = document.createElement("div");
    empty.className = "folder-empty";
    empty.textContent = "未找到匹配文件夹";
    folderList.appendChild(empty);
    return;
  }

  const matchedSelectedIndex = visibleOptions.findIndex((item) => item.id === selectedFolderID);
  activeIndex = matchedSelectedIndex >= 0 ? matchedSelectedIndex : 0;

  visibleOptions.forEach((option, index) => {
    const row = document.createElement("button");
    row.type = "button";
    row.className = "folder-option";
    row.setAttribute("role", "option");
    row.setAttribute("aria-selected", String(option.id === selectedFolderID));
    row.title = option.path;

    const visualDepth = isSearching ? 0 : Math.min(option.depth, 6);
    row.style.setProperty("--depth", String(visualDepth));

    if (option.id === selectedFolderID) {
      row.classList.add("is-selected");
    }
    if (index === activeIndex) {
      row.classList.add("is-active");
    }

    const main = document.createElement("span");
    main.className = "folder-option-main";

    const nameEl = document.createElement("span");
    nameEl.className = "folder-option-name";
    nameEl.textContent = option.name;
    main.appendChild(nameEl);

    if (isSearching && option.depth > 0 && option.path) {
      const pathEl = document.createElement("span");
      pathEl.className = "folder-option-path";
      pathEl.textContent = option.path;
      main.appendChild(pathEl);
    }

    row.appendChild(main);

    if (option.id === selectedFolderID) {
      const checkEl = document.createElement("span");
      checkEl.className = "folder-option-check";
      checkEl.textContent = "✓";
      row.appendChild(checkEl);
    }

    row.addEventListener("mouseenter", () => {
      activeIndex = index;
      updateActiveOptionUI({ scrollIntoView: false });
    });

    row.addEventListener("click", () => {
      void handleFolderSelect(option.id);
    });

    folderList.appendChild(row);
  });

  updateActiveOptionUI({ scrollIntoView: true });
}

function updateActiveOptionUI({ scrollIntoView }) {
  const rows = folderList.querySelectorAll(".folder-option");
  rows.forEach((row, index) => {
    row.classList.toggle("is-active", index === activeIndex);
  });

  if (scrollIntoView && activeIndex >= 0 && rows[activeIndex]) {
    rows[activeIndex].scrollIntoView({ block: "nearest" });
  }
}

async function handleFolderSelect(nextFolderID) {
  if (!isConnected || isBusy) return;
  const normalizedNext = normalizeFolderID(nextFolderID);
  closePicker();

  if (!savedPaperID) {
    selectedFolderID = normalizedNext;
    renderFolderTrigger();
    return;
  }

  if (normalizedNext === savedFolderID) {
    selectedFolderID = normalizedNext;
    renderFolderTrigger();
    return;
  }

  isBusy = true;
  syncControls();
  setMessage(`正在移动到「${folderDisplayName(normalizedNext)}」...`);

  try {
    const response = await fetch(`${connectorBaseURL()}/connector/assignFolder`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json"
      },
      body: JSON.stringify({
        paperID: savedPaperID,
        previousFolderID: savedFolderID,
        targetFolderID: normalizedNext
      })
    });
    const result = (await response.json().catch(() => null)) ?? {};

    if (!response.ok || result.ok !== true || result.paperID !== savedPaperID) {
      if (response.status === 404) {
        await loadFolders({ applyDefault: false });
      }
      throw new Error(result.error || `移动失败：${response.status}`);
    }

    savedFolderID = normalizeFolderID(result.folderID !== undefined ? result.folderID : normalizedNext);
    selectedFolderID = savedFolderID;
    renderFolderTrigger();
    setMessage(`已移动至「${folderDisplayName(savedFolderID)}」`);
  } catch (error) {
    selectedFolderID = savedFolderID;
    renderFolderTrigger();
    setMessage(error.message || "移动文件夹失败。", true);
  } finally {
    isBusy = false;
    syncControls();
  }
}

function normalizeFolderID(value) {
  if (typeof value !== "string") {
    return null;
  }
  const trimmed = value.trim();
  return trimmed ? trimmed : null;
}

function hasFolder(folderID) {
  return folders.some((folder) => folder.id === folderID);
}

function folderDisplayName(folderID) {
  if (!folderID) {
    return ROOT_FOLDER_LABEL;
  }
  const found = folders.find((folder) => folder.id === folderID);
  return found ? found.name : ROOT_FOLDER_LABEL;
}

async function loadCurrentPageCandidate() {
  try {
    const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
    if (!tab?.id || !isSupportedPageURL(tab.url || "")) {
      setMessage("当前页面不可抓取。", true);
      return;
    }

    const urlCandidate = collectURLCandidate(tab.url || "", tab.title || "");
    let pageCandidate = null;
    let scriptError = null;

    try {
      const [result] = await chrome.scripting.executeScript({
        target: { tabId: tab.id },
        func: collectPaperCandidate
      });
      pageCandidate = result?.result || null;
    } catch (error) {
      scriptError = error;
    }

    currentCandidate = mergeCandidates(pageCandidate, urlCandidate, tab);

    if (!currentCandidate?.pdfURL) {
      if (scriptError) {
        setMessage(scriptError.message || "读取当前页面失败。", true);
        return;
      }
      setMessage("当前页面没有可识别的 PDF。", true);
      return;
    }

    titleEl.textContent = currentCandidate.title || "未命名论文";
    urlEl.textContent = currentCandidate.pdfURL;
    previewEl.hidden = false;
    setMessage("");
    syncControls();
  } catch (error) {
    setMessage(error.message || "读取当前页面失败。", true);
  }
}

function isSupportedPageURL(value) {
  if (/^https?:/i.test(value)) {
    return true;
  }

  try {
    const url = new URL(value);
    return ["file", "src", "url"].some((name) => /^https?:/i.test(url.searchParams.get(name) || ""));
  } catch {
    return false;
  }
}

function mergeCandidates(pageCandidate, urlCandidate, tab) {
  const primary = pageCandidate?.pdfURL ? pageCandidate : (urlCandidate || pageCandidate);
  if (!primary) {
    return null;
  }

  const title = [pageCandidate?.title, urlCandidate?.title, tab.title]
    .map(cleanPageTitle)
    .find(Boolean) || "";

  return {
    ...primary,
    pageURL: primary.pageURL || tab.url || urlCandidate?.pageURL || "",
    sourceURL: primary.sourceURL || tab.url || urlCandidate?.sourceURL || "",
    pdfURL: primary.pdfURL || urlCandidate?.pdfURL || "",
    title,
    authors: primary.authors || urlCandidate?.authors || [],
    tags: Array.from(new Set([...(primary.tags || []), ...(urlCandidate?.tags || []), "browser"])),
    fileName: title ? `${title}.pdf` : ""
  };
}

function collectURLCandidate(pageURL, pageTitle) {
  const pdfURL = inferPDFURLFromURL(pageURL);
  if (!pdfURL) {
    return null;
  }

  const title = cleanPageTitle(pageTitle);
  return {
    pageURL,
    sourceURL: pageURL,
    pdfURL,
    title,
    authors: [],
    year: null,
    venue: "",
    doi: "",
    abstract: "",
    tags: ["browser"],
    fileName: title ? `${title}.pdf` : ""
  };
}

function cleanPageTitle(value) {
  const title = String(value || "")
    .replace(/\s+-\s+Google Chrome$/i, "")
    .replace(/\s+/g, " ")
    .trim();
  const placeholder = /^(?:untitled(?: paper| document)?|unnamed paper|document|draft|paper|download|pdf(?:\.js)?(?: viewer)?|view pdf|full[- ]text(?: pdf)?|未命名(?:论文)?|无标题|论文|下载|打开 PDF)$/i;
  const urlOrFilename = /(?:\b[\w-]+:\/\/|\bwww\.|\b[\w-]+\.[a-z]{2,}(?:[/_?#])|\.(?:pdf|docx?|tex)(?:[?#].*)?$)/i;
  const identifier = /^(?:10\.\d{4,9}\/|(?:arxiv|doi|pii)\s*:|\d{4}\.\d{4,5}(?:v\d+)?\b|[a-z][a-z-]+[/_]\d{7}(?:v\d+)?$)/i;
  if (placeholder.test(title) || urlOrFilename.test(title) || identifier.test(title)) {
    return "";
  }
  return title;
}

function inferPDFURLFromURL(value) {
  let url;
  try {
    url = new URL(value);
  } catch {
    return "";
  }

  const embeddedURL = ["file", "src", "url"]
    .map((name) => url.searchParams.get(name) || "")
    .find((candidate) => /^https?:/i.test(candidate));
  if (embeddedURL) {
    return inferPDFURLFromURL(embeddedURL) || embeddedURL.split("#")[0];
  }

  if (!/^https?:$/i.test(url.protocol)) {
    return "";
  }

  const arxivPDF = normalizedArxivURL(url, "pdf");
  if (arxivPDF) {
    return arxivPDF;
  }

  const arxivPage = normalizedArxivURL(url, "abs|html");
  if (arxivPage) {
    return arxivPage;
  }

  if (/\.pdf$/i.test(url.pathname) || /\/pdf(?:\/|$)/i.test(url.pathname)) {
    url.hash = "";
    return url.href;
  }

  return "";
}

function normalizedArxivURL(url, kind) {
  if (!/(^|\.)arxiv\.org$/i.test(url.hostname)) {
    return "";
  }

  const match = url.pathname.match(new RegExp(`^/(?:${kind})/(.+?)(?:\\.pdf)?$`, "i"));
  if (!match?.[1]) {
    return "";
  }

  const arxivID = match[1].replace(/\.pdf$/i, "");
  return `https://arxiv.org/pdf/${arxivID}.pdf`;
}

function setMessage(message, isError = false) {
  messageEl.textContent = message;
  messageEl.classList.toggle("is-error", isError);
}

function collectPaperCandidate() {
  const bySelector = (selectors) => {
    for (const selector of selectors) {
      const node = document.querySelector(selector);
      const value = node?.content || node?.textContent || "";
      const trimmed = value.trim();
      if (trimmed) {
        return trimmed;
      }
    }
    return "";
  };

  const allMeta = (selectors) => {
    const values = [];
    for (const selector of selectors) {
      for (const node of document.querySelectorAll(selector)) {
        const value = (node.content || node.textContent || "").trim();
        if (value && !values.includes(value)) {
          values.push(value);
        }
      }
    }
    return values;
  };

  const absoluteURL = (value) => {
    try {
      return new URL(value, window.location.href).href;
    } catch {
      return "";
    }
  };

  const inferPDFURL = () => {
    const linkedPDF = document.querySelector('link[type="application/pdf"][href]');
    if (linkedPDF?.href) {
      return absoluteURL(linkedPDF.href);
    }

    const metaPDF = bySelector([
      'meta[name="citation_pdf_url"]',
      'meta[name="bepress_citation_pdf_url"]',
      'meta[property="og:pdf"]'
    ]);
    if (metaPDF) {
      return absoluteURL(metaPDF);
    }

    if (/\.pdf($|[?#])/i.test(window.location.href)) {
      return window.location.href.split("#")[0];
    }

    const arxivPDFMatch = window.location.href.match(/^https?:\/\/(?:www\.)?arxiv\.org\/pdf\/([^?#]+?)(?:\.pdf)?(?:[?#]|$)/i);
    if (arxivPDFMatch) {
      return `https://arxiv.org/pdf/${arxivPDFMatch[1].replace(/\.pdf$/i, "")}.pdf`;
    }

    const arxivMatch = window.location.href.match(/^https?:\/\/(?:www\.)?arxiv\.org\/(?:abs|html)\/([^?#]+)/i);
    if (arxivMatch) {
      return `https://arxiv.org/pdf/${arxivMatch[1]}.pdf`;
    }

    const links = Array.from(document.querySelectorAll("a[href]"));
    const pdfLink = links.find((link) => {
      const href = link.getAttribute("href") || "";
      const text = (link.textContent || "").trim();
      return /\.pdf($|[?#])/i.test(href) ||
        /\/pdf(\/|$|[?#])/i.test(href) ||
        /^pdf$/i.test(text) ||
        /download pdf/i.test(text);
    });

    return pdfLink ? absoluteURL(pdfLink.getAttribute("href")) : "";
  };

  const parseYear = (value) => {
    const match = String(value || "").match(/\b(19|20)\d{2}\b/);
    return match ? Number(match[0]) : null;
  };

  const title = bySelector([
    'meta[name="citation_title"]',
    'meta[name="dc.title"]',
    'meta[property="og:title"]',
    "title"
  ]);
  const authors = allMeta([
    'meta[name="citation_author"]',
    'meta[name="dc.creator"]',
    'meta[property="article:author"]'
  ]);
  const date = bySelector([
    'meta[name="citation_publication_date"]',
    'meta[name="citation_date"]',
    'meta[name="dc.date"]',
    'meta[property="article:published_time"]'
  ]);
  const venue = bySelector([
    'meta[name="citation_journal_title"]',
    'meta[name="citation_conference_title"]',
    'meta[name="citation_publisher"]',
    'meta[name="dc.publisher"]'
  ]);
  const doi = bySelector([
    'meta[name="citation_doi"]',
    'meta[name="dc.identifier"]'
  ]).replace(/^doi:\s*/i, "");
  const abstract = bySelector([
    'meta[name="citation_abstract"]',
    'meta[name="description"]',
    'meta[property="og:description"]'
  ]);
  const pdfURL = inferPDFURL();
  const fileName = title ? `${title}.pdf` : "";

  return {
    pageURL: window.location.href,
    sourceURL: window.location.href,
    pdfURL,
    title,
    authors,
    year: parseYear(date),
    venue,
    doi,
    abstract,
    tags: ["browser"],
    fileName
  };
}
