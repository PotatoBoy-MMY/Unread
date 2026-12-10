#!/usr/bin/env python3
# 作用：PaperReader PDF 全文翻译 sidecar，封装 BabelDOC 并通过本地 HTTP 桥接兼容 Microsoft/OpenAI/Anthropic/Gemini 与术语表。
# 运行：由 BabelDOCPDFTranslationEngine 以子进程调用（--job /path/to/job.json 或 --probe）。
# 输入：JSON 任务描述（含 input_pdf、output_dir、lang_in、lang_out、pages、engine 与可选 glossary）。
# 输出：向 stdout 逐行输出协议 JSON Lines 事件（ready/stage/progress/log/result/failed）。
# 注意事项：上游日志重定向至 stderr；使用 Microsoft/Anthropic/Gemini 或自定义术语表时会在 127.0.0.1 启动临时回环代理并在退出时关闭。
"""PaperReader PDF 全文翻译引擎 sidecar。

本进程把 PDFMathTranslate-next（排版内核为 BabelDOC）包装成稳定的 JSON Lines 协议，
由 macOS 客户端以子进程方式托管。客户端只依赖下面的协议，不依赖上游任何 Python API。

设计要点：
1. 直接驱动 BabelDOC 的 async_translate，不经过 pdf2zh_next 的调试分支，
   因此不会产生 `*.decompressed.pdf` 这类上百 MB 的临时文件。
2. 上游日志一律转到 stderr，stdout 只承载协议事件。
3. 模型下载带多镜像回退（ModelScope / HF-Mirror / HuggingFace），并做 SHA3-256 校验。

用法：
    python pdf_translate_sidecar.py --job /path/to/job.json
    python pdf_translate_sidecar.py --probe
    cat job.json | python pdf_translate_sidecar.py

任务（job.json）字段：
    mode            "translate" | "prepare"，默认 translate
    input_pdf       源 PDF 绝对路径
    output_dir      输出目录绝对路径
    lang_in         源语言，默认 en
    lang_out        目标语言，默认 zh-Hans
    pages           可选，如 "1-5,8"
    qps             并发请求数，默认 4
    engine          {"kind": "google"} 或
                    {"kind": "openai", "base_url": ..., "api_key": ..., "model": ...,
                     "temperature": "0.2"}
    output          {"dual": true, "mono": true}
    watermark       是否给输出 PDF 加水印，默认 false

事件（stdout，每行一个 JSON 对象）：
    {"v":1,"event":"ready",...}
    {"v":1,"event":"stage","stage":"parsing","label":"解析版面","progress":0.0}
    {"v":1,"event":"progress","stage":"translating","label":"翻译正文","progress":42.5,"detail":"12/30"}
    {"v":1,"event":"log","level":"warning","message":"..."}
    {"v":1,"event":"result","dual_pdf":...,"mono_pdf":...,"seconds":12.3}
    {"v":1,"event":"failed","kind":"...","message":"..."}
"""

from __future__ import annotations

import argparse
import asyncio
from collections import Counter
import hashlib
import json
import logging
import os
import re
import signal
import statistics
import sys
import threading
import time
import traceback
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import quote, urlencode

PROTOCOL_VERSION = 1
_SIDECAR_REVISION = "2026-12-09.1"

# 上游把日志写到 stdout 会污染协议流：先复制真实 stdout，再把 fd 1 指向 stderr。
_protocol_stream = os.fdopen(os.dup(1), "w", encoding="utf-8", buffering=1)
os.dup2(2, 1)
sys.stdout = sys.stderr

# 上游阶段名 → 中文标签。键为 BabelDOC 的 stage 名称。
_STAGE_LABELS = {
    "Parse PDF and Create Intermediate Representation": "解析 PDF 结构",
    "DetectScannedFile": "检测扫描件",
    "Parse Page Layout": "分析页面版面",
    "Parse Paragraphs": "切分段落",
    "Parse Formulas and Styles": "识别公式与样式",
    "Automatic Term Extraction": "抽取术语",
    "Translate Paragraphs": "翻译正文",
    "Translate": "翻译正文",
    "Typesetting": "重排译文",
    "Add Fonts": "嵌入字体",
    "Generate drawing instructions": "生成绘制指令",
    "Subset font": "裁剪字体子集",
    "Save PDF": "生成 PDF",
}

_ASSETS = (
    {
        "name": "doclayout_yolo_docstructbench_imgsz1024.onnx",
        "sha3_256": "60be061226930524958b5465c8c04af3d7c03bcb0beb66454f5da9f792e3cf2a",
        "urls": [
            "https://www.modelscope.cn/models/AI-ModelScope/DocLayout-YOLO-DocStructBench-onnx/resolve/master/doclayout_yolo_docstructbench_imgsz1024.onnx",
            "https://hf-mirror.com/wybxc/DocLayout-YOLO-DocStructBench-onnx/resolve/main/doclayout_yolo_docstructbench_imgsz1024.onnx",
            "https://huggingface.co/wybxc/DocLayout-YOLO-DocStructBench-onnx/resolve/main/doclayout_yolo_docstructbench_imgsz1024.onnx?download=true",
        ],
    },
    {
        "name": "ch_PP-OCRv4_det_infer.onnx",
        "sha3_256": "062f4619afe91b33147c033acadecbb53f2a7b99ac703d157b96d5b10948da5e",
        "urls": [
            "https://hf-mirror.com/spaces/RapidAI/RapidOCR/resolve/main/models/text_det/ch_PP-OCRv4_det_infer.onnx",
            "https://huggingface.co/spaces/RapidAI/RapidOCR/resolve/main/models/text_det/ch_PP-OCRv4_det_infer.onnx",
        ],
    },
)


def emit(**payload) -> None:
    payload["v"] = PROTOCOL_VERSION
    try:
        _protocol_stream.write(json.dumps(payload, ensure_ascii=False) + "\n")
        _protocol_stream.flush()
    except (BrokenPipeError, ValueError):
        os._exit(0)


def stage_label(stage: str) -> str:
    if stage in _STAGE_LABELS:
        return _STAGE_LABELS[stage]
    for key, label in _STAGE_LABELS.items():
        if key.lower() in stage.lower() or stage.lower() in key.lower():
            return label
    return stage


def normalize_language(code: str) -> str:
    mapping = {
        "zh-hans": "zh-CN",
        "zh_cn": "zh-CN",
        "zh-cn": "zh-CN",
        "zh": "zh-CN",
        "zh-hant": "zh-TW",
        "zh-tw": "zh-TW",
        "zh-hk": "zh-TW",
        "en-us": "en",
    }
    return mapping.get(code.strip().lower(), code.strip())


class _LogBridge(logging.Handler):
    """把上游 warning 及以上日志转成协议事件，避免客户端只看到静默卡住。"""

    def emit(self, record: logging.LogRecord) -> None:
        if record.levelno < logging.WARNING:
            return
        message = record.getMessage().strip()
        if not message:
            return
        emit(event="log", level=record.levelname.lower(), message=message[:1500])


def _format_glossary_instruction(glossary: list[dict] | None) -> str:
    pairs: list[str] = []
    for item in glossary or []:
        if not isinstance(item, dict):
            continue
        source = str(item.get("source") or "").strip()
        target = str(item.get("target") or "").strip()
        if source and target:
            pairs.append(f"- {source} => {target}")
    if not pairs:
        return ""
    return (
        "Strictly follow this domain terminology glossary during translation:\n"
        + "\n".join(pairs)
    )


def _extract_message_text(content) -> str:
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        parts: list[str] = []
        for item in content:
            if isinstance(item, dict) and item.get("type") == "text":
                parts.append(str(item.get("text") or ""))
            elif isinstance(item, str):
                parts.append(item)
        return "\n".join(part for part in parts if part)
    return str(content or "")


def normalize_bing_language(code: str | None, *, is_source: bool = False) -> str:
    raw = str(code or "").strip()
    lowered = raw.lower()
    if is_source and lowered in {"", "auto", "auto-detect"}:
        return "auto-detect"
    mapping = {
        "zh-hans": "zh-Hans",
        "zh_cn": "zh-Hans",
        "zh-cn": "zh-Hans",
        "zh": "zh-Hans",
        "chinese": "zh-Hans",
        "中文": "zh-Hans",
        "简体中文": "zh-Hans",
        "zh-hant": "zh-Hant",
        "zh_tw": "zh-Hant",
        "zh-tw": "zh-Hant",
        "zh-hk": "zh-Hant",
        "en-us": "en",
        "en-gb": "en",
        "english": "en",
        "jp": "ja",
        "japanese": "ja",
        "korean": "ko",
    }
    return mapping.get(lowered, raw or ("auto-detect" if is_source else "zh-Hans"))


_CJK_PUNCT_NO_SPACE = "，。；：！？、（）《》【】「」『』"
_PLACEHOLDER_OR_TAG_RE = re.compile(r"<style\b[^>]*>|</style>|\{[^{}]+\}", re.IGNORECASE)
_THINK_BLOCK_RE = re.compile(r"<think>.*?</think>", re.IGNORECASE | re.DOTALL)
_V_PLACEHOLDER_VARIANT_RE = re.compile(r"[{\uFF5B]\s*v\s*(\d+)\s*[}\uFF5D]", re.IGNORECASE)
_REASONING_ONLY_MODEL_RE = re.compile(
    r"^(?:o1|o3|o4-mini|gpt-5|deepseek-reasoner)(?:[-_.].*)?$",
    re.IGNORECASE,
)


def _is_cjk_lang(lang_out: str | None) -> bool:
    code = str(lang_out or "").upper()
    return any(
        token in code
        for token in ("ZH", "CN", "TW", "HK", "HANS", "HANT", "JA", "JP", "KO", "KR")
    )


def _is_reasoning_only_model(model_name: str | None) -> bool:
    raw = str(model_name or "").strip()
    if not raw:
        return False
    leaf = raw.split("/")[-1].strip()
    return bool(_REASONING_ONLY_MODEL_RE.match(leaf))


def strip_thinking_blocks(text: str) -> str:
    if not text:
        return text
    cleaned = _THINK_BLOCK_RE.sub("", text)
    if cleaned != text:
        return cleaned.strip()
    return text


def normalize_placeholder_variants(text: str, placeholders=None) -> str:
    if not text:
        return text
    result = text
    for placeholder in placeholders or []:
        formula_token = getattr(placeholder, "placeholder", None)
        if formula_token:
            match = re.fullmatch(r"\{([A-Za-z_]+)(\d+)\}", str(formula_token).strip())
            if match:
                prefix = re.escape(match.group(1))
                digits = re.escape(match.group(2))
                variant_re = re.compile(
                    rf"[{{｛]\s*{prefix}\s*{digits}\s*[}}｝]",
                    re.IGNORECASE,
                )
                result = variant_re.sub(lambda _: formula_token, result)
            else:
                regex_pattern = getattr(placeholder, "regex_pattern", None)
                if regex_pattern:
                    normalized_candidate = result.replace("｛", "{").replace("｝", "}")
                    try:
                        if re.search(regex_pattern, normalized_candidate, re.IGNORECASE):
                            result = re.sub(
                                regex_pattern,
                                lambda _: formula_token,
                                normalized_candidate,
                                flags=re.IGNORECASE,
                            )
                    except re.error:
                        pass
            continue

        left_placeholder = getattr(placeholder, "left_placeholder", None)
        right_placeholder = getattr(placeholder, "right_placeholder", None)
        pid = getattr(placeholder, "id", None)
        if left_placeholder and pid is not None:
            left_variant_re = re.compile(
                rf"[<＜]\s*style\s+id\s*=\s*['\"]?\s*{re.escape(str(pid))}\s*['\"]?\s*[>＞]",
                re.IGNORECASE,
            )
            result = left_variant_re.sub(lambda _: left_placeholder, result)
        if right_placeholder:
            right_variant_re = re.compile(
                r"[<＜]\s*/\s*style\s*[>＞]",
                re.IGNORECASE,
            )
            result = right_variant_re.sub(lambda _: right_placeholder, result)
    return result


def normalize_cjk_spacing(text: str, lang_out: str) -> str:
    if not text or not _is_cjk_lang(lang_out):
        return text

    masked: list[str] = []

    def _mask(match: re.Match) -> str:
        idx = len(masked)
        masked.append(match.group(0))
        return f"\uE000{idx}\uE001"

    work = _PLACEHOLDER_OR_TAG_RE.sub(_mask, text)
    punct_class = re.escape(_CJK_PUNCT_NO_SPACE)
    work = re.sub(rf"([{punct_class}])[ \t\r\n]+", r"\1", work)
    work = re.sub(rf"[ \t\r\n]+([{punct_class}])", r"\1", work)
    work = re.sub(
        r"(?<=[\u4e00-\u9fff\u3400-\u4dbf])[ \t]+(?=[\u4e00-\u9fff\u3400-\u4dbf])",
        "",
        work,
    )
    work = re.sub(r"[ \t]{2,}", " ", work)

    def _unmask(match: re.Match) -> str:
        return masked[int(match.group(1))]

    work = re.sub(r"\uE000(\d+)\uE001", _unmask, work)
    return work.strip()


def _protected_spans_for_insertion(text: str) -> list[tuple[int, int]]:
    spans: list[tuple[int, int]] = []
    for pattern in (
        _PLACEHOLDER_OR_TAG_RE,
        re.compile(r"[A-Za-z0-9]+(?:[._-][A-Za-z0-9]+)*"),
    ):
        for match in pattern.finditer(text):
            spans.append((match.start(), match.end()))
    return spans


def _safe_insertion_index(text: str, raw_index: int) -> int:
    idx = max(0, min(len(text), raw_index))
    spans = _protected_spans_for_insertion(text)
    for _ in range(len(spans) + 1):
        moved = False
        for start, end in spans:
            if start < idx < end:
                idx = end if (idx - start) >= (end - idx) else start
                moved = True
                break
        if not moved:
            break
    return max(0, min(len(text), idx))


def recover_missing_formula_placeholders(input_text, output: str) -> str:
    placeholders = getattr(input_text, "placeholders", None) or []
    if not placeholders:
        return output

    source_text = getattr(input_text, "unicode", "") or ""
    missing: list[tuple[int, str, bool]] = []
    for placeholder in placeholders:
        token = getattr(placeholder, "placeholder", None)
        regex_pattern = getattr(placeholder, "regex_pattern", None)
        if not token or not regex_pattern:
            continue
        if re.search(regex_pattern, output, flags=re.IGNORECASE):
            continue

        src_match = re.search(regex_pattern, source_text, flags=re.IGNORECASE)
        if src_match is not None:
            pos = src_match.start()
            tail = source_text[src_match.end() :]
            at_end = bool(
                re.fullmatch(r"[\s.,;:!?。，；：！？'\"”’)\]]*", tail)
            )
        else:
            pos = len(source_text)
            at_end = True
        missing.append((pos, token, at_end))

    if not missing:
        return output

    missing.sort(key=lambda item: item[0])
    result = output
    inserted_offset = 0
    src_len = max(len(source_text), 1)

    for src_pos, token, at_end in missing:
        if at_end:
            result = result + token
            continue
        target_idx = int(round((src_pos / src_len) * len(output))) + inserted_offset
        safe_idx = _safe_insertion_index(result, target_idx)
        result = result[:safe_idx] + token + result[safe_idx:]
        inserted_offset += len(token)

    return result


def split_bing_chunks(text: str, max_chars: int = 900) -> list[str]:
    cleaned = text.replace("\r\n", "\n").replace("\r", "\n").strip()
    if not cleaned:
        return []
    if len(cleaned) <= max_chars:
        return [cleaned]

    chunks: list[str] = []
    current = ""

    def flush_current() -> None:
        nonlocal current
        if current.strip():
            chunks.append(current.strip())
        current = ""

    def _adjust_end_for_placeholders(seg: str, start: int, end: int) -> int:
        if end >= len(seg):
            return end
        for match in _PLACEHOLDER_OR_TAG_RE.finditer(seg):
            if match.start() < end < match.end():
                if match.start() > start:
                    return match.start()
                return match.end()
        return end

    def append_segment(segment: str) -> None:
        nonlocal current
        seg = segment.strip()
        if not seg:
            return
        if len(seg) > max_chars:
            flush_current()
            start = 0
            while start < len(seg):
                end = min(len(seg), start + max_chars)
                if end < len(seg):
                    ws = seg.rfind(" ", start, end)
                    if ws > start:
                        end = ws
                    end = _adjust_end_for_placeholders(seg, start, end)
                part = seg[start:end].strip()
                if part:
                    chunks.append(part)
                start = end
                while start < len(seg) and seg[start].isspace():
                    start += 1
            return
        if not current:
            current = seg
        elif len(current) + 1 + len(seg) <= max_chars:
            current = f"{current} {seg}"
        else:
            flush_current()
            current = seg

    for para in cleaned.split("\n"):
        para = para.strip()
        if not para:
            continue
        if len(para) <= max_chars:
            append_segment(para)
        else:
            parts = re.split(r"(?<=[.!?。！？;；])\s+", para)
            for part in parts:
                append_segment(part)
    flush_current()
    return chunks


def _join_translated_chunks(parts: list[str], lang_out: str) -> str:
    cleaned = [part.strip() for part in parts if part and part.strip()]
    if not cleaned:
        return ""
    if not _is_cjk_lang(lang_out):
        return " ".join(cleaned)
    joined = cleaned[0]
    for part in cleaned[1:]:
        if joined[-1].isascii() and joined[-1].isalnum() and part[0].isascii() and part[0].isalnum():
            joined += " " + part
        else:
            joined += part
    return normalize_cjk_spacing(joined, lang_out)


class _BingWebTranslator:
    """使用 cn.bing.com/translator 免 VPN 免密钥网页翻译接口（线程安全缓存会话令牌）。"""

    _ENTRY_URL = "https://cn.bing.com/translator"
    _UA = (
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    )

    def __init__(self, *, lang_in: str = "auto-detect", lang_out: str = "zh-Hans") -> None:
        import httpx

        self.lang_in = normalize_bing_language(lang_in, is_source=True)
        self.lang_out = normalize_bing_language(lang_out, is_source=False)
        self._lock = threading.Lock()
        self._client = httpx.Client(timeout=20.0, follow_redirects=True)
        self._session: dict | None = None
        self._counter = 0

    def close(self) -> None:
        with self._lock:
            try:
                self._client.close()
            except Exception:  # noqa: BLE001
                pass

    def _refresh_session_locked(self) -> dict:
        resp = self._client.get(
            self._ENTRY_URL,
            headers={
                "User-Agent": self._UA,
                "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8",
            },
        )
        resp.raise_for_status()
        html = resp.text
        ig_match = re.search(r'IG\s*:\s*"([A-Za-z0-9_-]+)"', html)
        iid_match = re.search(r'data-iid="([^"]+)"', html) or re.search(r"(translator\.\d+)", html)
        helper_match = re.search(
            r'params_(?:AbusePreventionHelper|RichTranslateHelper)\s*=\s*\[\s*(\d+)\s*,\s*["\']([^"\']+)["\']\s*,\s*(\d+)\s*\]',
            html,
        )
        if not ig_match or not helper_match:
            if "captcha" in html.lower() or "challenge" in html.lower():
                raise RuntimeError("微软翻译页面触发了人机验证（Captcha），请稍后重试。")
            raise RuntimeError("无法从微软翻译页面解析会话令牌（IG/token）。")
        ttl_ms = int(helper_match.group(3))
        expires_at = time.monotonic() + max(60.0, ttl_ms / 1000.0 - 120.0)
        host = resp.url.host or "cn.bing.com"
        self._session = {
            "host": host,
            "referer": str(resp.url),
            "ig": ig_match.group(1),
            "iid": iid_match.group(1) if iid_match else "translator.5023",
            "key": helper_match.group(1),
            "token": helper_match.group(2),
            "expires_at": expires_at,
        }
        self._counter = 0
        return self._session

    def _lease_session(self, *, force_refresh: bool = False) -> tuple[dict, int]:
        with self._lock:
            if (
                force_refresh
                or self._session is None
                or time.monotonic() >= self._session["expires_at"]
            ):
                self._refresh_session_locked()
            assert self._session is not None
            self._counter += 1
            return dict(self._session), self._counter

    def _invalidate_session(self, token: str) -> None:
        with self._lock:
            if self._session is not None and self._session.get("token") == token:
                self._session = None

    def _translate_chunk(self, chunk: str) -> str:
        for attempt in range(2):
            sess, index = self._lease_session(force_refresh=attempt > 0)
            host = sess["host"]
            url = (
                f"https://{host}/ttranslatev3?isVertical=1"
                f"&IG={quote(sess['ig'], safe='')}"
                f"&IID={quote(sess['iid'], safe='.')}&SFX={index}"
            )
            form_body = urlencode(
                {
                    "fromLang": self.lang_in,
                    "to": self.lang_out,
                    "text": chunk,
                    "tryFetchingGenderDebiasedTranslations": "true",
                    "token": sess["token"],
                    "key": sess["key"],
                }
            )
            resp = self._client.post(
                url,
                content=form_body.encode("utf-8"),
                headers={
                    "User-Agent": self._UA,
                    "Content-Type": "application/x-www-form-urlencoded; charset=utf-8",
                    "Referer": sess.get("referer") or f"https://{host}/translator",
                    "Origin": f"https://{host}",
                    "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8",
                },
            )
            if resp.status_code in {401, 403}:
                try:
                    err_json = resp.json()
                except ValueError:
                    err_json = {}
                if isinstance(err_json, dict) and err_json.get("ShowCaptcha"):
                    self._invalidate_session(sess["token"])
                    raise RuntimeError("微软翻译触发了人机验证（Captcha），请稍后重试。")
                if attempt == 0:
                    self._invalidate_session(sess["token"])
                    continue
                if host.lower() != "cn.bing.com":
                    raise RuntimeError(
                        f"微软免费网页接口在当前代理/VPN 出口（{host}）被风控拦截（HTTP {resp.status_code}）。可在代理软件将 cn.bing.com 设为直连，或在「设置 → 翻译 → 微软翻译」填写免费 Azure 密钥。"
                    )
            if resp.status_code == 429:
                raise RuntimeError("429 Too Many Requests from Microsoft Translator")
            resp.raise_for_status()
            payload = resp.json()
            if isinstance(payload, dict):
                if payload.get("ShowCaptcha"):
                    self._invalidate_session(sess["token"])
                    raise RuntimeError("微软翻译触发了人机验证（Captcha），请稍后重试。")
                status_code = payload.get("statusCode")
                if status_code in {205, 400, 401} and attempt == 0:
                    self._invalidate_session(sess["token"])
                    continue
                raise RuntimeError(
                    f"微软翻译返回错误：{payload.get('errorMessage') or status_code or '未知错误'}"
                )
            if isinstance(payload, list) and payload:
                translations = payload[0].get("translations") or []
                if translations:
                    text = str(translations[0].get("text") or "").strip()
                    if text:
                        return text
            raise RuntimeError("微软翻译返回了空译文。")
        raise RuntimeError("微软翻译会话失效，请稍后重试。")

    def translate(self, text: str) -> str:
        stripped = text.strip()
        if not stripped:
            return ""
        chunks = split_bing_chunks(stripped, max_chars=900)
        translated_parts = [self._translate_chunk(chunk) for chunk in chunks]
        return _join_translated_chunks(translated_parts, self.lang_out)


class _AzureTranslator:
    """使用官方 Azure AI Translator v3 REST API（配置密钥时启用，VPN 与直连均稳定）。"""

    _DEFAULT_ENDPOINT = "https://api.cognitive.microsofttranslator.com"

    def __init__(
        self,
        *,
        api_key: str,
        endpoint: str = "",
        region: str = "",
        lang_in: str = "auto-detect",
        lang_out: str = "zh-Hans",
    ) -> None:
        import httpx

        self.api_key = api_key.strip()
        raw_base = endpoint.strip().rstrip("/") or self._DEFAULT_ENDPOINT
        if raw_base.lower().endswith("/translate"):
            self.translate_url = raw_base
        else:
            self.translate_url = f"{raw_base}/translate"
        self.region = region.strip()
        self.lang_in = normalize_bing_language(lang_in, is_source=True)
        self.lang_out = normalize_bing_language(lang_out, is_source=False)
        self._client = httpx.Client(timeout=20.0, follow_redirects=True)

    def close(self) -> None:
        try:
            self._client.close()
        except Exception:  # noqa: BLE001
            pass

    def _translate_chunk(self, chunk: str) -> str:
        params: dict[str, str] = {
            "api-version": "3.0",
            "to": self.lang_out,
        }
        if self.lang_in and self.lang_in != "auto-detect":
            params["from"] = self.lang_in
        headers = {
            "Ocp-Apim-Subscription-Key": self.api_key,
            "Content-Type": "application/json; charset=utf-8",
            "X-ClientTraceId": str(uuid.uuid4()),
        }
        if self.region:
            headers["Ocp-Apim-Subscription-Region"] = self.region

        resp = self._client.post(
            self.translate_url,
            params=params,
            headers=headers,
            json=[{"Text": chunk}],
        )
        if resp.status_code == 429:
            raise RuntimeError("429 Too Many Requests from Azure Translator")
        if resp.status_code >= 400:
            try:
                err_msg = ((resp.json() or {}).get("error") or {}).get("message") or ""
            except ValueError:
                err_msg = resp.text[:300]
            if resp.status_code in {401, 403}:
                raise RuntimeError(
                    f"Azure 微软翻译鉴权失败（{resp.status_code}）：{err_msg}。请检查密钥与区域（Region）。"
                )
            raise RuntimeError(f"Azure 微软翻译错误（{resp.status_code}）：{err_msg}")

        payload = resp.json()
        if isinstance(payload, list) and payload:
            translations = payload[0].get("translations") or []
            if translations:
                text = str(translations[0].get("text") or "").strip()
                if text:
                    return text
        raise RuntimeError("Azure 微软翻译返回了空译文。")

    def translate(self, text: str) -> str:
        stripped = text.strip()
        if not stripped:
            return ""
        chunks = split_bing_chunks(stripped, max_chars=10_000)
        translated_parts = [self._translate_chunk(chunk) for chunk in chunks]
        return _join_translated_chunks(translated_parts, self.lang_out)


class _LocalTranslationBridgeProxy:
    """将 OpenAI /chat/completions 请求透明桥接到 Microsoft/Anthropic/Gemini 接口并注入术语表。"""

    def __init__(
        self,
        *,
        target_kind: str,
        upstream_base_url: str,
        api_key: str,
        default_model: str,
        glossary_instruction: str,
        lang_in: str = "auto-detect",
        lang_out: str = "zh-Hans",
        region: str = "",
    ) -> None:
        self.target_kind = target_kind
        self.upstream_base_url = upstream_base_url.rstrip("/")
        self.api_key = api_key
        self.default_model = default_model
        self.glossary_instruction = glossary_instruction
        self.lang_out = lang_out
        if target_kind == "microsoft":
            if api_key.strip():
                self._bing_translator = _AzureTranslator(
                    api_key=api_key,
                    endpoint=upstream_base_url,
                    region=region,
                    lang_in=lang_in,
                    lang_out=lang_out,
                )
            else:
                self._bing_translator = _BingWebTranslator(lang_in=lang_in, lang_out=lang_out)
            self._http_client = None
        else:
            import httpx

            self._bing_translator = None
            self._http_client = httpx.Client(timeout=180.0, follow_redirects=True)
        self._server: ThreadingHTTPServer | None = None
        self._thread: threading.Thread | None = None
        self.port: int = 0

    @property
    def openai_base_url(self) -> str:
        return f"http://127.0.0.1:{self.port}/v1"

    def start(self) -> None:
        bridge = self

        class _Handler(BaseHTTPRequestHandler):
            def log_message(self, format: str, *args) -> None:  # noqa: A002
                return

            def do_POST(self) -> None:  # noqa: N802
                length = int(self.headers.get("Content-Length") or 0)
                raw_body = self.rfile.read(length) if length > 0 else b"{}"
                try:
                    payload = json.loads(raw_body.decode("utf-8"))
                    status_code, response_obj = bridge.forward_chat_completion(payload)
                except Exception as exc:  # noqa: BLE001
                    status_code = 502
                    response_obj = {"error": {"message": f"Local bridge error: {exc}"}}

                encoded = json.dumps(response_obj, ensure_ascii=False).encode("utf-8")
                self.send_response(status_code)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(encoded)))
                self.end_headers()
                self.wfile.write(encoded)

        self._server = ThreadingHTTPServer(("127.0.0.1", 0), _Handler)
        self.port = int(self._server.server_address[1])
        self._thread = threading.Thread(target=self._server.serve_forever, daemon=True)
        self._thread.start()

    def close(self) -> None:
        if self._server is not None:
            try:
                self._server.shutdown()
                self._server.server_close()
            except Exception:  # noqa: BLE001
                pass
            self._server = None
        self._thread = None
        if self._bing_translator is not None:
            self._bing_translator.close()
        if self._http_client is not None:
            try:
                self._http_client.close()
            except Exception:  # noqa: BLE001
                pass
            self._http_client = None

    def _translate_microsoft_segment(self, source: str) -> str:
        assert self._bing_translator is not None
        stripped = source.strip()
        if not stripped:
            return ""
        expected_tokens = list(dict.fromkeys(_V_PLACEHOLDER_VARIANT_RE.findall(stripped)))
        expected_placeholders = [f"{{v{num}}}" for num in expected_tokens]
        translated = self._bing_translator.translate(stripped)
        translated = _V_PLACEHOLDER_VARIANT_RE.sub(lambda m: f"{{v{m.group(1)}}}", translated)
        if _is_cjk_lang(self.lang_out):
            translated = normalize_cjk_spacing(translated, self.lang_out)
        if expected_placeholders:
            class _InputProxy:
                def __init__(self, src_text: str, tokens: list[str]) -> None:
                    self.unicode = src_text
                    self.placeholders = []
                    for tok in tokens:
                        num = tok[2:-1]
                        p = type(
                            "_FormulaTok",
                            (),
                            {
                                "placeholder": tok,
                                "regex_pattern": rf"{{\s*v\s*{re.escape(num)}\s*}}",
                            },
                        )()
                        self.placeholders.append(p)

            translated = recover_missing_formula_placeholders(
                _InputProxy(stripped, expected_placeholders),
                translated,
            )
        return translated

    def _translate_microsoft_prompt(self, user_prompt: str) -> str:
        assert self._bing_translator is not None
        stripped = user_prompt.strip()
        if not stripped:
            return ""
        marker = "Now translate the following text:\n\n"
        if marker in user_prompt:
            source = user_prompt.split(marker, 1)[1].strip()
            return self._translate_microsoft_segment(source)

        # BabelDOC 批量 JSON 模式（[{"id": ..., "input": ...}, ...]）
        if "\n[" in user_prompt:
            candidate = user_prompt[user_prompt.rindex("\n[") + 1 :].strip()
            try:
                items = json.loads(candidate)
            except ValueError:
                items = None
            if (
                isinstance(items, list)
                and items
                and all(isinstance(item, dict) and ("input" in item or "text" in item) for item in items)
            ):
                results = []
                for item in items:
                    src = str(item.get("input") if "input" in item else item.get("text") or "")
                    translated = self._translate_microsoft_segment(src) if src.strip() else ""
                    results.append({"id": item.get("id"), "output": translated})
                return json.dumps(results, ensure_ascii=False)

        for alt_marker in ("Source Text:\n", "Text to translate:\n"):
            if alt_marker in user_prompt:
                source = user_prompt.split(alt_marker, 1)[1].strip()
                return self._translate_microsoft_segment(source)

        return self._translate_microsoft_segment(stripped)

    def _inject_glossary(self, messages: list[dict]) -> list[dict]:
        updated = [dict(msg) for msg in messages if isinstance(msg, dict)]
        if not self.glossary_instruction:
            return updated
        if updated and str(updated[0].get("role") or "").lower() == "system":
            existing = _extract_message_text(updated[0].get("content"))
            updated[0]["content"] = (
                f"{existing}\n\n{self.glossary_instruction}".strip()
            )
            return updated
        return [{"role": "system", "content": self.glossary_instruction}] + updated

    def forward_chat_completion(self, payload: dict) -> tuple[int, dict]:
        import httpx

        model = str(payload.get("model") or self.default_model)
        messages = self._inject_glossary(payload.get("messages") or [])
        temperature = payload.get("temperature")

        if self.target_kind == "microsoft":
            user_messages = [
                _extract_message_text(msg.get("content"))
                for msg in (payload.get("messages") or [])
                if isinstance(msg, dict) and str(msg.get("role") or "user").lower() != "system"
            ]
            prompt_text = user_messages[-1] if user_messages else ""
            try:
                translated = self._translate_microsoft_prompt(prompt_text)
            except Exception as exc:  # noqa: BLE001
                msg = str(exc)
                code = 429 if "429" in msg else 502
                return code, {"error": {"message": msg}}
            return 200, {
                "id": "microsoft-bridge",
                "object": "chat.completion",
                "model": model,
                "choices": [
                    {
                        "index": 0,
                        "message": {
                            "role": "assistant",
                            "content": translated,
                        },
                        "finish_reason": "stop",
                    }
                ],
            }

        if self.target_kind in {"openai", "llm"}:
            url = (
                self.upstream_base_url
                if self.upstream_base_url.endswith("/chat/completions")
                else f"{self.upstream_base_url}/chat/completions"
            )
            forward_body = dict(payload)
            forward_body["messages"] = messages
            forward_body["model"] = model
            if _is_reasoning_only_model(model):
                forward_body.pop("temperature", None)
            headers = {"Content-Type": "application/json"}
            if self.api_key:
                headers["Authorization"] = f"Bearer {self.api_key}"
            assert self._http_client is not None
            resp = self._http_client.post(url, headers=headers, json=forward_body)
            try:
                data = resp.json()
            except ValueError:
                return resp.status_code, {"error": {"message": resp.text[:800]}}
            if resp.status_code < 400 and isinstance(data, dict):
                for choice in data.get("choices") or []:
                    if isinstance(choice, dict):
                        msg = choice.get("message")
                        if isinstance(msg, dict) and isinstance(msg.get("content"), str):
                            msg["content"] = strip_thinking_blocks(msg["content"])
            return resp.status_code, data

        if self.target_kind == "anthropic":
            base = self.upstream_base_url or "https://api.anthropic.com"
            if base.endswith("/messages"):
                url = base
            elif base.endswith("/v1"):
                url = f"{base}/messages"
            else:
                url = f"{base}/v1/messages"

            system_parts: list[str] = []
            chat_messages: list[dict] = []
            for msg in messages:
                role = str(msg.get("role") or "user").lower()
                text = _extract_message_text(msg.get("content"))
                if not text:
                    continue
                if role == "system":
                    system_parts.append(text)
                else:
                    normalized_role = "assistant" if role == "assistant" else "user"
                    if chat_messages and chat_messages[-1]["role"] == normalized_role:
                        chat_messages[-1]["content"] += "\n\n" + text
                    else:
                        chat_messages.append(
                            {
                                "role": normalized_role,
                                "content": text,
                            }
                        )
            if not chat_messages:
                chat_messages.append({"role": "user", "content": ""})

            req_body: dict = {
                "model": model,
                "max_tokens": int(payload.get("max_tokens") or 4096),
                "messages": chat_messages,
            }
            if system_parts:
                req_body["system"] = "\n\n".join(system_parts)
            if temperature is not None:
                req_body["temperature"] = float(temperature)

            headers = {
                "x-api-key": self.api_key,
                "anthropic-version": "2023-06-01",
                "content-type": "application/json",
            }
            assert self._http_client is not None
            resp = self._http_client.post(url, headers=headers, json=req_body)
            if resp.status_code >= 400:
                try:
                    return resp.status_code, resp.json()
                except ValueError:
                    return resp.status_code, {"error": {"message": resp.text[:800]}}

            data = resp.json()
            text_blocks = [
                str(block.get("text") or "")
                for block in (data.get("content") or [])
                if isinstance(block, dict) and block.get("type") == "text"
            ]
            reply_content = strip_thinking_blocks("".join(text_blocks))
            return 200, {
                "id": data.get("id") or "anthropic-bridge",
                "object": "chat.completion",
                "model": model,
                "choices": [
                    {
                        "index": 0,
                        "message": {
                            "role": "assistant",
                            "content": reply_content,
                        },
                        "finish_reason": "stop",
                    }
                ],
                "usage": data.get("usage") or {},
            }

        if self.target_kind == "gemini":
            base = (self.upstream_base_url or "https://generativelanguage.googleapis.com/v1beta").rstrip("/")
            normalized_model = model[len("models/"):] if model.startswith("models/") else model
            encoded_model = quote(normalized_model, safe="._-")
            if ":generateContent" in base:
                url = base
            elif base.endswith("/models"):
                url = f"{base}/{encoded_model}:generateContent"
            else:
                url = f"{base}/models/{encoded_model}:generateContent"

            system_parts = []
            contents: list[dict] = []
            for msg in messages:
                role = str(msg.get("role") or "user").lower()
                text = _extract_message_text(msg.get("content"))
                if not text:
                    continue
                if role == "system":
                    system_parts.append(text)
                else:
                    normalized_role = "model" if role == "assistant" else "user"
                    if contents and contents[-1]["role"] == normalized_role:
                        contents[-1]["parts"].append({"text": text})
                    else:
                        contents.append(
                            {
                                "role": normalized_role,
                                "parts": [{"text": text}],
                            }
                        )
            if not contents:
                contents.append({"role": "user", "parts": [{"text": ""}]})

            req_body = {"contents": contents}
            if system_parts:
                req_body["systemInstruction"] = {
                    "parts": [{"text": "\n\n".join(system_parts)}]
                }
            gen_cfg: dict = {}
            if temperature is not None:
                gen_cfg["temperature"] = float(temperature)
            if payload.get("max_tokens") is not None:
                gen_cfg["maxOutputTokens"] = int(payload["max_tokens"])
            if gen_cfg:
                req_body["generationConfig"] = gen_cfg

            headers = {
                "x-goog-api-key": self.api_key,
                "content-type": "application/json",
            }
            assert self._http_client is not None
            resp = self._http_client.post(url, headers=headers, json=req_body)
            if resp.status_code >= 400:
                try:
                    return resp.status_code, resp.json()
                except ValueError:
                    return resp.status_code, {"error": {"message": resp.text[:800]}}

            data = resp.json()
            candidates = data.get("candidates") or []
            parts = (
                ((candidates[0] or {}).get("content") or {}).get("parts") or []
                if candidates
                else []
            )
            reply_text = strip_thinking_blocks("".join(
                str(part.get("text") or "")
                for part in parts
                if isinstance(part, dict) and not part.get("thought")
            ))
            return 200, {
                "id": "gemini-bridge",
                "object": "chat.completion",
                "model": model,
                "choices": [
                    {
                        "index": 0,
                        "message": {
                            "role": "assistant",
                            "content": reply_text,
                        },
                        "finish_reason": "stop",
                    }
                ],
            }

        raise ValueError(f"不支持的桥接翻译引擎：{self.target_kind}")


def build_settings(job: dict, proxy_base_url: str | None = None):
    from pdf2zh_next.config.model import SettingsModel
    from pdf2zh_next.config.translate_engine_model import GoogleSettings, OpenAISettings

    engine = job.get("engine") or {}
    kind = (engine.get("kind") or "google").lower()
    output = job.get("output") or {}

    if kind == "google":
        engine_settings = GoogleSettings()
    elif kind == "microsoft":
        engine_settings = OpenAISettings(
            openai_model="microsoft-translate",
            openai_base_url=proxy_base_url,
            openai_api_key="microsoft-bridge",
            openai_temperature=None,
            openai_send_temprature=False,
        )
    elif kind in {"openai", "llm", "anthropic", "gemini"}:
        effective_base_url = proxy_base_url or engine.get("base_url") or None
        model_name = engine.get("model") or "gpt-4o-mini"
        reasoning_only = _is_reasoning_only_model(model_name)
        raw_temp = engine.get("temperature")
        if reasoning_only:
            openai_temperature = None
            openai_send_temprature = False
        elif raw_temp is not None:
            openai_temperature = str(raw_temp)
            openai_send_temprature = True
        else:
            openai_temperature = None
            openai_send_temprature = False
        engine_settings = OpenAISettings(
            openai_model=model_name,
            openai_base_url=effective_base_url,
            openai_api_key=engine.get("api_key") or "local-no-key",
            openai_temperature=openai_temperature,
            openai_send_temprature=openai_send_temprature,
        )
    else:
        raise ValueError(f"不支持的翻译引擎：{kind}")

    requested_qps = int(job.get("qps") or 4)
    has_microsoft_key = bool(str(engine.get("api_key") or "").strip())
    effective_qps = min(requested_qps, 2) if (kind == "microsoft" and not has_microsoft_key) else requested_qps
    pages_expr = str(job.get("pages") or "").strip() or None

    settings = SettingsModel(
        basic={"debug": False, "input_files": set()},
        translation={
            "lang_in": normalize_language(job.get("lang_in") or "en"),
            "lang_out": normalize_language(job.get("lang_out") or "zh-Hans"),
            "output": str(job["output_dir"]),
            "qps": effective_qps,
            # 谷歌翻译和微软翻译不支持 LLM 术语抽取，交给上游自动关闭。
            "no_auto_extract_glossary": kind in {"google", "microsoft"},
        },
        pdf={
            "pages": pages_expr,
            "no_dual": not bool(output.get("dual", True)),
            "no_mono": not bool(output.get("mono", True)),
            "disable_rich_text_translate": kind in {"microsoft", "google"},
            "only_include_translated_page": bool(pages_expr),
            "watermark_output_mode": "watermarked" if job.get("watermark") else "no_watermark",
        },
        translate_engine_settings=engine_settings,
    )
    return settings


# MARK: - 资源准备


def _verify(path: Path, sha3_hex: str) -> bool:
    if not path.exists():
        return False
    digest = hashlib.sha3_256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest() == sha3_hex


def _download(url: str, target: Path, timeout: float = 120.0) -> None:
    import httpx

    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.with_suffix(target.suffix + ".part")
    with httpx.stream("GET", url, follow_redirects=True, timeout=timeout) as response:
        response.raise_for_status()
        with tmp.open("wb") as handle:
            for chunk in response.iter_bytes(chunk_size=1 << 20):
                handle.write(chunk)
    tmp.replace(target)


def ensure_models() -> None:
    from babeldoc.const import get_cache_file_path

    for asset in _ASSETS:
        target = Path(get_cache_file_path(asset["name"], "models"))
        if _verify(target, asset["sha3_256"]):
            continue
        last_error: Exception | None = None
        for url in asset["urls"]:
            try:
                emit(event="log", level="info", message=f"下载模型 {asset['name']}：{url.split('/')[2]}")
                _download(url, target)
                if _verify(target, asset["sha3_256"]):
                    break
                last_error = RuntimeError(f"{asset['name']} 校验失败")
            except Exception as exc:  # noqa: BLE001 - 逐个镜像回退
                last_error = exc
                continue
        else:
            raise RuntimeError(f"无法获取版面模型 {asset['name']}：{last_error}")


def run_prepare() -> int:
    emit(event="stage", stage="prepare", label="准备版面模型", progress=0.0)
    ensure_models()
    emit(event="stage", stage="prepare-fonts", label="准备字体与编码表", progress=60.0)

    import babeldoc.assets.assets as assets

    error_box: list[BaseException] = []

    def _warmup() -> None:
        try:
            assets.warmup()
        except BaseException as exc:  # noqa: BLE001
            error_box.append(exc)

    # warmup 内部在线程里跑 asyncio，异常不会向上抛，这里补一层兜底校验。
    thread = threading.Thread(target=_warmup)
    thread.start()
    thread.join()
    if error_box:
        raise error_box[0]

    from babeldoc.assets.assets import get_doclayout_onnx_model_path, get_table_detection_rapidocr_model_path

    get_doclayout_onnx_model_path()
    get_table_detection_rapidocr_model_path()
    emit(event="stage", stage="prepare", label="准备完成", progress=100.0)
    emit(event="result", dual_pdf=None, mono_pdf=None, seconds=0.0, prepared=True)
    return 0


# MARK: - 翻译


_BABELDOC_PATCH_LOCK = threading.Lock()
_BABELDOC_PATCHED = False


def _patch_babeldoc_runtime() -> None:
    """在不修改 venv 源码的前提下修补 BabelDOC 0.5.24 已知排版与样式污染缺陷。"""
    global _BABELDOC_PATCHED
    with _BABELDOC_PATCH_LOCK:
        if _BABELDOC_PATCHED:
            return

        from babeldoc.format.pdf.document_il import il_version_1
        from babeldoc.format.pdf.document_il.midend.il_translator import ILTranslator
        from babeldoc.format.pdf.document_il.midend.paragraph_finder import ParagraphFinder
        from babeldoc.format.pdf.document_il.midend.styles_and_formulas import StylesAndFormulas
        from babeldoc.format.pdf.document_il.midend.typesetting import Typesetting
        from babeldoc.format.pdf.document_il.utils.layout_helper import (
            get_character_layout,
            is_character_in_formula_layout,
        )

        # 1. 修复 StylesAndFormulas._calculate_base_style：按字符众数计算基准样式，避免段尾蓝色链接污染整段。
        if not getattr(StylesAndFormulas._calculate_base_style, "_paperreader_patched", False):
            def _patched_calculate_base_style(self, paragraph):
                all_styles = []
                non_space_styles = []
                for comp in getattr(paragraph, "pdf_paragraph_composition", []) or []:
                    line = getattr(comp, "pdf_line", None)
                    chars = getattr(line, "pdf_character", None) if line else None
                    if not chars:
                        single_char = getattr(comp, "pdf_character", None)
                        chars = [single_char] if single_char is not None else []
                    for char in chars:
                        style = getattr(char, "pdf_style", None)
                        if style is None:
                            continue
                        all_styles.append(style)
                        ch = getattr(char, "char_unicode", None)
                        if ch is not None and str(ch).strip():
                            non_space_styles.append(style)

                styles = non_space_styles or all_styles
                if not styles:
                    return None

                font_ids = [s.font_id for s in styles if getattr(s, "font_id", None) is not None]
                font_id = Counter(font_ids).most_common(1)[0][0] if font_ids else None

                font_sizes = [float(s.font_size) for s in styles if getattr(s, "font_size", None) is not None]
                if font_sizes:
                    bucket_counts = Counter(round(sz, 2) for sz in font_sizes)
                    top_bucket = bucket_counts.most_common(1)[0][0]
                    matching_sizes = [sz for sz in font_sizes if round(sz, 2) == top_bucket]
                    font_size = Counter(matching_sizes).most_common(1)[0][0]
                else:
                    font_size = None

                raw_instrs = [
                    (s.graphic_state.passthrough_per_char_instruction or "").strip()
                    if getattr(s, "graphic_state", None) is not None
                    else ""
                    for s in styles
                ]
                mode_instr = Counter(raw_instrs).most_common(1)[0][0]
                graphic_state = il_version_1.GraphicState(
                    passthrough_per_char_instruction=mode_instr or None
                )

                return il_version_1.PdfStyle(
                    font_id=font_id,
                    font_size=font_size,
                    graphic_state=graphic_state,
                )

            _patched_calculate_base_style._paperreader_patched = True
            StylesAndFormulas._calculate_base_style = _patched_calculate_base_style

        # 2. 修复 ParagraphFinder._group_characters_into_paragraphs：吸收落在文本框边缘外的行尾残字。
        orig_group = ParagraphFinder._group_characters_into_paragraphs
        if not getattr(orig_group, "_paperreader_patched", False):
            def _patched_group_characters_into_paragraphs(self, page, layout_index, layout_map):
                paragraphs = orig_group(self, page, layout_index, layout_map)
                if not paragraphs or not getattr(page, "pdf_character", None):
                    return paragraphs

                for _ in range(6):
                    remaining = list(page.pdf_character)
                    if not remaining:
                        break

                    # 收集非竖排段落中的字符索引，便于按左/右邻居就近吸收
                    para_refs: list[tuple[object, list[tuple[object, object]]]] = []
                    for para in paragraphs:
                        if getattr(para, "vertical", False):
                            continue
                        refs = []
                        for comp in getattr(para, "pdf_paragraph_composition", []) or []:
                            ref = getattr(comp, "pdf_character", None)
                            if (
                                ref is not None
                                and not getattr(ref, "vertical", False)
                                and getattr(ref, "visual_bbox", None) is not None
                                and getattr(ref.visual_bbox, "box", None) is not None
                            ):
                                refs.append((comp, ref))
                        if refs:
                            para_refs.append((para, refs))
                    if not para_refs:
                        break

                    absorbed_ids: set[int] = set()
                    insertions: dict[int, tuple[object, list[tuple[int, bool, object]]]] = {}

                    for char in remaining:
                        if getattr(char, "vertical", False):
                            continue
                        ch_unicode = getattr(char, "char_unicode", None)
                        if not ch_unicode or str(ch_unicode).isspace():
                            continue
                        vb = getattr(char, "visual_bbox", None)
                        cb = getattr(vb, "box", None) if vb is not None else None
                        if cb is None:
                            continue
                        ch = cb.y2 - cb.y
                        if ch <= 0:
                            continue
                        if get_character_layout(char, layout_index, layout_map) is not None:
                            continue
                        if is_character_in_formula_layout(char, page, layout_index, layout_map) is not None:
                            continue
                        if self.is_isolated_formula(char):
                            continue

                        c_mid_y = (cb.y + cb.y2) * 0.5
                        c_xobj = getattr(char, "xobj_id", None)

                        best_choice = None
                        for para, refs in para_refs:
                            for comp, ref in refs:
                                if getattr(ref, "xobj_id", None) != c_xobj:
                                    continue
                                rb = ref.visual_bbox.box
                                rh = rb.y2 - rb.y
                                if rh <= 0:
                                    continue
                                y_overlap = min(cb.y2, rb.y2) - max(cb.y, rb.y)
                                r_mid_y = (rb.y + rb.y2) * 0.5
                                same_line = (
                                    y_overlap >= 0.45 * min(ch, rh)
                                ) or (
                                    abs(c_mid_y - r_mid_y) <= 0.45 * max(ch, rh)
                                )
                                if not same_line:
                                    continue

                                ref_style = getattr(ref, "pdf_style", None)
                                ref_fs = getattr(ref_style, "font_size", None) if ref_style else None
                                font_size = max(float(ref_fs or rh), 1.0)
                                min_gap = -max(font_size * 0.35, 3.0)
                                max_gap = max(font_size * 0.75, 6.0)
                                h_gap = max(cb.x - rb.x2, rb.x - cb.x2)
                                if not (min_gap <= h_gap <= max_gap):
                                    continue

                                score = abs(h_gap) + abs(c_mid_y - r_mid_y) * 0.5
                                if best_choice is None or score < best_choice[0]:
                                    insert_after = cb.x >= rb.x
                                    best_choice = (score, para, id(comp), insert_after)

                        if best_choice is not None:
                            _, target_para, target_comp_id, insert_after = best_choice
                            absorbed_ids.add(id(char))
                            bucket = insertions.setdefault(id(target_para), (target_para, []))
                            bucket[1].append((target_comp_id, insert_after, char))

                    if not absorbed_ids:
                        break

                    page.pdf_character = [c for c in remaining if id(c) not in absorbed_ids]
                    for para, ops in insertions.values():
                        after_map: dict[int, list[object]] = {}
                        before_map: dict[int, list[object]] = {}
                        for target_comp_id, insert_after, char in ops:
                            if insert_after:
                                after_map.setdefault(target_comp_id, []).append(char)
                            else:
                                before_map.setdefault(target_comp_id, []).append(char)

                        new_comps = []
                        for comp in para.pdf_paragraph_composition:
                            cid = id(comp)
                            for ch in sorted(
                                before_map.get(cid, []),
                                key=lambda c: c.visual_bbox.box.x,
                            ):
                                new_comps.append(il_version_1.PdfParagraphComposition(pdf_character=ch))
                            new_comps.append(comp)
                            for ch in sorted(
                                after_map.get(cid, []),
                                key=lambda c: c.visual_bbox.box.x,
                            ):
                                new_comps.append(il_version_1.PdfParagraphComposition(pdf_character=ch))
                        para.pdf_paragraph_composition = new_comps
                        self.update_paragraph_data(para)

                return paragraphs

            _patched_group_characters_into_paragraphs._paperreader_patched = True
            ParagraphFinder._group_characters_into_paragraphs = _patched_group_characters_into_paragraphs

        # 3. 修复 ILTranslator.parse_translate_output：剥离 <think>、归一化占位符、清理 CJK 多余空格并恢复丢失公式/引文占位符。
        orig_parse = ILTranslator.parse_translate_output
        if not getattr(orig_parse, "_paperreader_patched", False):
            def _patched_parse_translate_output(
                self,
                input_text,
                output: str,
                tracker=None,
                llm_translate_tracker=None,
            ):
                cleaned = strip_thinking_blocks(output or "")
                cleaned = normalize_placeholder_variants(
                    cleaned,
                    getattr(input_text, "placeholders", None),
                )
                lang_out = getattr(getattr(self, "translation_config", None), "lang_out", "")
                cleaned = normalize_cjk_spacing(cleaned, lang_out)
                cleaned = recover_missing_formula_placeholders(input_text, cleaned)
                return orig_parse(self, input_text, cleaned, tracker, llm_translate_tracker)

            _patched_parse_translate_output._paperreader_patched = True
            ILTranslator.parse_translate_output = _patched_parse_translate_output

        # 4. 修复 Typesetting：收敛 CJK 行距并协调同页单行/多行正文缩放比例。
        orig_layout_units = Typesetting._layout_typesetting_units
        if not getattr(orig_layout_units, "_paperreader_patched", False):
            def _patched_layout_typesetting_units(
                self,
                typesetting_units,
                box,
                scale,
                line_skip,
                paragraph,
                use_english_line_break=True,
            ):
                if getattr(self, "is_cjk", False) and line_skip >= 1.45:
                    line_skip = 1.32
                return orig_layout_units(
                    self,
                    typesetting_units,
                    box,
                    scale,
                    line_skip,
                    paragraph,
                    use_english_line_break,
                )

            _patched_layout_typesetting_units._paperreader_patched = True
            Typesetting._layout_typesetting_units = _patched_layout_typesetting_units

        orig_preprocess = Typesetting.preprocess_document
        if not getattr(orig_preprocess, "_paperreader_patched", False):
            _BODY_LABELS = {
                "plain text",
                "text",
                "paragraph",
                "content",
                "abstract",
                "paragraph_hybrid",
            }

            def _patched_preprocess_document(self, document, pbar):
                orig_preprocess(self, document, pbar)
                for page in getattr(document, "page", []) or []:
                    body_paras = []
                    for para in getattr(page, "pdf_paragraph", []) or []:
                        if getattr(para, "vertical", False):
                            continue
                        if getattr(para, "layout_label", None) not in _BODY_LABELS:
                            continue
                        box = getattr(para, "box", None)
                        style = getattr(para, "pdf_style", None)
                        fs = getattr(style, "font_size", None) if style is not None else None
                        opt_scale = getattr(para, "optimal_scale", None)
                        if box is None or fs is None or fs <= 0 or opt_scale is None:
                            continue
                        if box.y is None or box.y2 is None:
                            continue
                        body_paras.append((para, float(box.y2 - box.y), float(fs), float(opt_scale)))

                    multiline = [item for item in body_paras if item[1] >= item[2] * 2.1]
                    if not multiline:
                        continue
                    body_scale = statistics.median(item[3] for item in multiline)
                    if body_scale >= 0.99:
                        continue
                    ref_fs = statistics.median(item[2] for item in multiline)
                    if ref_fs <= 0:
                        continue

                    for para, height, fs, opt_scale in body_paras:
                        if height >= fs * 2.1:
                            continue
                        if abs(fs - ref_fs) <= ref_fs * 0.12 and opt_scale > body_scale + 0.04:
                            para.optimal_scale = body_scale

            _patched_preprocess_document._paperreader_patched = True
            Typesetting.preprocess_document = _patched_preprocess_document

        _BABELDOC_PATCHED = True


def _apply_cache_impact_params(translator, params: dict[str, str]) -> None:
    add_fn = getattr(translator, "add_cache_impact_parameters", None)
    if callable(add_fn):
        for key, value in params.items():
            add_fn(key, value)


def _install_translation_tracker(translator) -> dict:
    stats = {
        "attempted": 0,
        "succeeded": 0,
        "failed": 0,
        "first_error": None,
        "lock": threading.Lock(),
    }

    def _wrap_method(method_name: str) -> None:
        orig_fn = getattr(translator, method_name, None)
        if not callable(orig_fn):
            return

        def _wrapped(text, *args, **kwargs):
            if text is None:
                return orig_fn(text, *args, **kwargs)
            with stats["lock"]:
                stats["attempted"] += 1
            try:
                result = orig_fn(text, *args, **kwargs)
            except Exception as exc:
                with stats["lock"]:
                    stats["failed"] += 1
                    if stats["first_error"] is None:
                        stats["first_error"] = exc
                raise
            with stats["lock"]:
                stats["succeeded"] += 1
            return result

        setattr(translator, method_name, _wrapped)

    _wrap_method("translate")
    _wrap_method("llm_translate")
    return stats


async def run_translate(job: dict) -> int:
    from babeldoc.format.pdf.high_level import async_translate as babeldoc_translate
    from pdf2zh_next.high_level import create_babeldoc_config

    _patch_babeldoc_runtime()

    engine = job.get("engine") or {}
    engine_kind = (engine.get("kind") or "google").lower()
    glossary_instruction = _format_glossary_instruction(job.get("glossary"))
    needs_proxy = engine_kind in {"anthropic", "gemini", "microsoft"} or (
        engine_kind in {"openai", "llm"} and bool(glossary_instruction)
    )
    proxy: _LocalTranslationBridgeProxy | None = None
    if needs_proxy:
        proxy = _LocalTranslationBridgeProxy(
            target_kind=engine_kind,
            upstream_base_url=str(engine.get("base_url") or ""),
            api_key=str(engine.get("api_key") or ""),
            default_model=str(engine.get("model") or "gpt-4o-mini"),
            glossary_instruction="" if engine_kind == "microsoft" else glossary_instruction,
            lang_in=str(job.get("lang_in") or "auto-detect"),
            lang_out=str(job.get("lang_out") or "zh-Hans"),
            region=str(engine.get("region") or ""),
        )
        proxy.start()

    try:
        settings = build_settings(job, proxy_base_url=proxy.openai_base_url if proxy else None)
        settings.validate_settings()
        input_pdf = Path(job["input_pdf"]).expanduser().resolve()
        output_dir = Path(job["output_dir"]).expanduser().resolve()
        output_dir.mkdir(parents=True, exist_ok=True)

        emit(
            event="ready",
            engine=settings.translate_engine_settings.translate_engine_type,
            input_pdf=str(input_pdf),
            output_dir=str(output_dir),
        )

        ensure_models()
        config = create_babeldoc_config(settings, input_pdf)
        glossary_sha = (
            hashlib.sha256(glossary_instruction.encode("utf-8")).hexdigest()[:16]
            if glossary_instruction
            else ""
        )
        microsoft_mode = (
            ("azure" if str(engine.get("api_key") or "").strip() else "bing")
            if engine_kind == "microsoft"
            else ""
        )
        cache_params = {
            "paperreader_sidecar_rev": _SIDECAR_REVISION,
            "glossary_sha": glossary_sha,
            "microsoft_mode": microsoft_mode,
        }
        _apply_cache_impact_params(config.translator, cache_params)
        term_translator = getattr(config, "term_extraction_translator", None)
        if term_translator is not None and term_translator is not config.translator:
            _apply_cache_impact_params(term_translator, cache_params)
        translation_stats = _install_translation_tracker(config.translator)
        _ACTIVE_CONFIG.append(config)

        last_stage = None
        async for event in babeldoc_translate(translation_config=config):
            event_type = event.get("type")
            if event_type in {"progress_start", "progress_update", "progress_end"}:
                stage = event.get("stage") or "processing"
                label = stage_label(stage)
                if stage != last_stage:
                    last_stage = stage
                    emit(event="stage", stage=stage, label=label, progress=0.0)
                overall = event.get("overall_progress")
                stage_progress = event.get("stage_progress")
                progress = float(overall if overall is not None else (stage_progress or 0.0))
                emit(
                    event="progress",
                    stage=stage,
                    label=label,
                    progress=round(max(0.0, min(100.0, progress)), 1),
                    detail=f"{event.get('stage_current', 0)}/{event.get('stage_total', 0)}",
                )
            elif event_type == "finish":
                result = event.get("translate_result")
                dual = getattr(result, "no_watermark_dual_pdf_path", None) or getattr(result, "dual_pdf_path", None)
                mono = getattr(result, "no_watermark_mono_pdf_path", None) or getattr(result, "mono_pdf_path", None)
                if (
                    translation_stats["attempted"] > 0
                    and translation_stats["succeeded"] == 0
                    and translation_stats["failed"] > 0
                ):
                    for artifact_path in (dual, mono):
                        if artifact_path:
                            try:
                                Path(artifact_path).unlink(missing_ok=True)
                            except OSError:
                                pass
                    _remove_temp_artifacts(output_dir)
                    err = translation_stats["first_error"] or RuntimeError("所有段落翻译均失败。")
                    emit(
                        event="failed",
                        kind="engine",
                        message=friendly_error(err, engine_kind),
                    )
                    return 2
                _remove_temp_artifacts(output_dir)
                emit(
                    event="result",
                    dual_pdf=str(dual) if dual else None,
                    mono_pdf=str(mono) if mono else None,
                    seconds=float(getattr(result, "total_seconds", 0.0) or 0.0),
                )
                return 0
            elif event_type == "error":
                emit(
                    event="failed",
                    kind="engine",
                    message=friendly_error(RuntimeError(str(event.get("error") or "翻译失败")), engine_kind),
                )
                return 2
        emit(event="failed", kind="engine", message="引擎未返回结果就结束了。")
        return 2
    finally:
        if proxy is not None:
            proxy.close()


def _remove_temp_artifacts(output_dir: Path) -> None:
    """清理上游可能留下的中间文件，避免占满用户磁盘。"""
    for pattern in ("*.decompressed.pdf", "*.part"):
        for path in output_dir.glob(pattern):
            try:
                path.unlink()
            except OSError:
                pass


def friendly_error(exc: BaseException, engine_kind: str) -> str:
    """把上游的英文异常翻译成用户能据此行动的中文提示。"""
    text = str(exc)
    lowered = text.lower()
    if "retryerror" in lowered or "429" in lowered or "too many requests" in lowered:
        if engine_kind == "google":
            return "谷歌翻译接口返回 429（请求过多/被限流）。可稍后重试，或在「设置 → 翻译」中改用微软翻译或 LLM 翻译。"
        if engine_kind == "microsoft":
            return "微软翻译接口返回 429（请求过多/被限流）。请稍后重试，或在「设置 → 翻译」中改用 LLM 翻译。"
        return "翻译服务返回 429（请求过多）。请降低并发数或稍后重试。"
    if "captcha" in lowered or "人机验证" in text:
        return "微软翻译触发了人机验证（Captcha），请稍后重试或改用 LLM 翻译。"
    if "insufficient_quota" in lowered or "quota" in lowered or "balance" in lowered:
        return "翻译服务额度或余额不足，请检查账号配额或在「设置 → 翻译」中切换服务。"
    if "401" in lowered or "invalid api key" in lowered or "unauthorized" in lowered:
        return "翻译服务拒绝了 API Key（401）。请检查「设置 → 翻译」中的密钥与接口地址。"
    if "403" in lowered or "forbidden" in lowered:
        return "翻译服务拒绝访问（403）。请检查账号权限、区域配置或网络出口。"
    if "404" in lowered or "not found" in lowered:
        return "翻译接口地址或模型不存在（404）。请检查「设置 → 翻译」中的接口地址与模型名。"
    if "400" in lowered or "bad request" in lowered:
        return f"翻译请求参数被服务拒收（400），请检查模型名与接口配置：{text[:240]}"
    if "ssl" in lowered or "certificate" in lowered:
        return "TLS/SSL 证书校验失败，请检查代理配置或接口地址。"
    if "connection" in lowered or "timed out" in lowered or "timeout" in lowered:
        return "无法连接翻译服务（网络超时）。请检查网络或接口地址。"
    if "no space left" in lowered:
        return "磁盘空间不足，无法生成译文 PDF。"
    return text[:600]


_ACTIVE_CONFIG: list = []


def main() -> int:
    parser = argparse.ArgumentParser(add_help=True)
    parser.add_argument("--job")
    parser.add_argument("--probe", action="store_true")
    args = parser.parse_args()

    if args.probe:
        import babeldoc
        import pdf2zh_next

        emit(
            event="ready",
            probe=True,
            pdf2zh_version=getattr(pdf2zh_next, "__version__", "unknown"),
            babeldoc_version=getattr(babeldoc, "__version__", "unknown"),
            python=sys.version.split()[0],
        )
        return 0

    raw = Path(args.job).read_text(encoding="utf-8") if args.job else sys.stdin.read()
    job = json.loads(raw)

    logging.basicConfig(
        level=logging.WARNING, stream=sys.stderr, format="%(levelname)s %(name)s %(message)s"
    )
    logging.getLogger().addHandler(_LogBridge())
    for name in ("pdf2zh_next", "babeldoc"):
        logging.getLogger(name).setLevel(logging.WARNING)
    # 关闭 loop 时 asyncio 会打印 "Task was destroyed but it is pending"，对用户没有意义。
    logging.getLogger("asyncio").setLevel(logging.CRITICAL)

    if job.get("mode") == "prepare":
        try:
            return run_prepare()
        except Exception as exc:  # noqa: BLE001
            traceback.print_exc()
            emit(event="failed", kind=type(exc).__name__, message=str(exc)[:1500])
            return 1

    loop = asyncio.new_event_loop()
    asyncio.set_event_loop(loop)

    def handle_term(signum, frame):
        for config in _ACTIVE_CONFIG:
            try:
                config.cancel_translation()
            except Exception:  # noqa: BLE001
                pass
        for task in asyncio.all_tasks(loop):
            task.cancel()

    signal.signal(signal.SIGTERM, handle_term)
    signal.signal(signal.SIGINT, handle_term)

    try:
        return loop.run_until_complete(run_translate(job))
    except asyncio.CancelledError:
        emit(event="failed", kind="cancelled", message="翻译已取消。")
        return 3
    except Exception as exc:  # noqa: BLE001 - 需要把任何失败翻译成协议事件
        traceback.print_exc()
        emit(
            event="failed",
            kind=type(exc).__name__,
            message=friendly_error(exc, (job.get("engine") or {}).get("kind", "google")),
        )
        return 1
    finally:
        try:
            loop.close()
        except Exception:
            pass


if __name__ == "__main__":
    raise SystemExit(main())
