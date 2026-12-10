const CONNECTOR_BASE_URL = "http://127.0.0.1:23192";

const statusEl = document.getElementById("status");
const messageEl = document.getElementById("message");
const saveButton = document.getElementById("save-button");
const previewEl = document.getElementById("paper-preview");
const titleEl = document.getElementById("paper-title");
const urlEl = document.getElementById("paper-url");

let currentCandidate = null;

document.addEventListener("DOMContentLoaded", async () => {
  await refreshConnectorStatus();
  await loadCurrentPageCandidate();
});

saveButton.addEventListener("click", async () => {
  if (!currentCandidate?.pdfURL) {
    setMessage("未找到 PDF 链接。", true);
    return;
  }

  saveButton.disabled = true;
  setMessage("正在保存...");

  try {
    const response = await fetch(`${CONNECTOR_BASE_URL}/connector/savePaper`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json"
      },
      body: JSON.stringify(currentCandidate)
    });
    const result = await response.json().catch(() => ({}));

    if (!response.ok || result.ok === false) {
      throw new Error(result.error || `保存失败：${response.status}`);
    }

    setMessage(`已保存：${result.title || currentCandidate.title || "论文"}`);
  } catch (error) {
    setMessage(error.message || "保存失败。", true);
    saveButton.disabled = false;
  }
});

async function refreshConnectorStatus() {
  try {
    const response = await fetch(`${CONNECTOR_BASE_URL}/connector/ping`);
    if (!response.ok) {
      throw new Error("服务未就绪");
    }
    statusEl.textContent = "本机服务已连接";
  } catch {
    statusEl.textContent = "请先打开不读论文";
  }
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
    saveButton.disabled = false;
    setMessage("");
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
  messageEl.style.color = isError ? "#a7352a" : "";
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
