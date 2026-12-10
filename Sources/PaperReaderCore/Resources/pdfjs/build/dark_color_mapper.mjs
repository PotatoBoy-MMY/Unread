//
//  dark_color_mapper.mjs
//  PaperReaderCore
//
//  作用：为 PDF.js 阅读器提供基于 OKLab 感知亮度单调映射与保色相色域裁剪的动态纸面配色映射算法。
//  运行：由 build/pdf.mjs 与 viewer.js 在 WKWebView 渲染页面矢量、文字、渐变与图案时导入调用，也可由 Node 直接导入测试。
//  输入：原始 sRGB 颜色分量 (r, g, b) 或 CSS 颜色字符串、绘制角色，以及由 paperReaderSetActiveTheme 注入的活动纸面主题。
//  输出：映射后的 RGB 三元组或 CSS 颜色字符串，保证不同深浅纸面预设与微调参数下均具备清晰对比度。
//  注意事项：本模块零 DOM 依赖；Luminosity Soft Mask 蒙版绘制及栅格位图不应经过本映射；保留经典深色导出常量兼容契约测试。
//

export const PAPER_READER_DARK_BACKGROUND = [38, 42, 51];
export const PAPER_READER_DARK_FOREGROUND = [224, 228, 236];
export const PAPER_READER_DARK_BACKGROUND_HEX = "#262a33";
export const PAPER_READER_DARK_FOREGROUND_HEX = "#e0e4ec";

const DARK_COLOR_CACHE_LIMIT = 4096;
const darkColorCache = new Map();

function clampChannel(value) {
  if (!Number.isFinite(value)) {
    return 0;
  }
  return Math.max(0, Math.min(255, Math.round(value)));
}

function srgbToLinear(channel) {
  const v = clampChannel(channel) / 255;
  return v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
}

function linearToSrgb(value) {
  const c = Math.max(0, Math.min(1, value));
  const encoded = c <= 0.0031308 ? 12.92 * c : 1.055 * (c ** (1 / 2.4)) - 0.055;
  return Math.max(0, Math.min(255, Math.round(encoded * 255)));
}

function rgbToOklab(r, g, b) {
  const lr = srgbToLinear(r);
  const lg = srgbToLinear(g);
  const lb = srgbToLinear(b);
  const l = Math.cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb);
  const m = Math.cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb);
  const s = Math.cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb);
  return [
    0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
  ];
}

function oklabToLinearRgb(L, a, b) {
  const l_ = L + 0.3963377774 * a + 0.2158037573 * b;
  const m_ = L - 0.1055613458 * a - 0.0638541728 * b;
  const s_ = L - 0.0894841775 * a - 1.2914855480 * b;
  const l = l_ * l_ * l_;
  const m = m_ * m_ * m_;
  const s = s_ * s_ * s_;
  return [
    +4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
  ];
}

function isInLinearGamut(rgb) {
  return (
    rgb[0] >= -1e-4 && rgb[0] <= 1.0001
    && rgb[1] >= -1e-4 && rgb[1] <= 1.0001
    && rgb[2] >= -1e-4 && rgb[2] <= 1.0001
  );
}

function toHexColor(r, g, b) {
  const hr = clampChannel(r).toString(16).padStart(2, "0");
  const hg = clampChannel(g).toString(16).padStart(2, "0");
  const hb = clampChannel(b).toString(16).padStart(2, "0");
  return `#${hr}${hg}${hb}`;
}

let activeBackground = [...PAPER_READER_DARK_BACKGROUND];
let activeForeground = [...PAPER_READER_DARK_FOREGROUND];
let activeBackgroundHex = PAPER_READER_DARK_BACKGROUND_HEX;
let activeForegroundHex = PAPER_READER_DARK_FOREGROUND_HEX;
let activeBgLab = rgbToOklab(...activeBackground);
let activeFgLab = rgbToOklab(...activeForeground);
let activeIsDark = true;

function isValidRGBTriple(value) {
  return Array.isArray(value)
    && value.length === 3
    && value.every(channel => typeof channel === "number" && Number.isFinite(channel));
}

export function paperReaderRelativeLuminance(r, g, b) {
  return 0.2126 * srgbToLinear(r) + 0.7152 * srgbToLinear(g) + 0.0722 * srgbToLinear(b);
}

export function paperReaderContrastRatio(rgb1, rgb2) {
  const l1 = paperReaderRelativeLuminance(rgb1[0], rgb1[1], rgb1[2]);
  const l2 = paperReaderRelativeLuminance(rgb2[0], rgb2[1], rgb2[2]);
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
}

export function paperReaderSetActiveTheme(theme) {
  if (theme && isValidRGBTriple(theme.background) && isValidRGBTriple(theme.foreground)) {
    activeBackground = theme.background.map(clampChannel);
    activeForeground = theme.foreground.map(clampChannel);
    activeBackgroundHex = toHexColor(...activeBackground);
    activeForegroundHex = toHexColor(...activeForeground);
    activeBgLab = rgbToOklab(...activeBackground);
    activeFgLab = rgbToOklab(...activeForeground);
    activeIsDark = theme.isDark !== undefined
      ? Boolean(theme.isDark)
      : paperReaderRelativeLuminance(...activeBackground) < 0.4;
  } else {
    activeBackground = [...PAPER_READER_DARK_BACKGROUND];
    activeForeground = [...PAPER_READER_DARK_FOREGROUND];
    activeBackgroundHex = PAPER_READER_DARK_BACKGROUND_HEX;
    activeForegroundHex = PAPER_READER_DARK_FOREGROUND_HEX;
    activeBgLab = rgbToOklab(...activeBackground);
    activeFgLab = rgbToOklab(...activeForeground);
    activeIsDark = true;
  }
  darkColorCache.clear();
}

export function paperReaderGetActiveForegroundHex() {
  return activeForegroundHex;
}

export function paperReaderGetActiveTheme() {
  return {
    background: [...activeBackground],
    foreground: [...activeForeground],
    backgroundHex: activeBackgroundHex,
    foregroundHex: activeForegroundHex,
    isDark: activeIsDark,
  };
}

if (globalThis.__paperReaderInitialTheme) {
  paperReaderSetActiveTheme(globalThis.__paperReaderInitialTheme);
}

export function paperReaderMapDarkRGBTuple(r, g, b, role = "content") {
  const cr = clampChannel(r);
  const cg = clampChannel(g);
  const cb = clampChannel(b);

  if (cr === 255 && cg === 255 && cb === 255) {
    return [...activeBackground];
  }
  if (cr === 0 && cg === 0 && cb === 0) {
    return [...activeForeground];
  }

  const [L, a, bCh] = rgbToOklab(cr, cg, cb);
  const chroma = Math.hypot(a, bCh);

  if (role === "background" && L > 0.94 && chroma < 0.025) {
    return [...activeBackground];
  }

  const t = Math.max(0, Math.min(1, 1 - L));
  const targetL = activeBgLab[0] + t * (activeFgLab[0] - activeBgLab[0]);
  const neutralWeight = Math.max(0, 1 - chroma / 0.025);
  const baseA = (activeBgLab[1] + t * (activeFgLab[1] - activeBgLab[1])) * neutralWeight;
  const baseB = (activeBgLab[2] + t * (activeFgLab[2] - activeBgLab[2])) * neutralWeight;

  const chromaScale = activeIsDark && L > 0.72 && chroma > 0.01 ? 1.15 : 1.0;
  const targetA = baseA + a * chromaScale;
  const targetB = baseB + bCh * chromaScale;

  let linear = oklabToLinearRgb(targetL, targetA, targetB);
  if (!isInLinearGamut(linear)) {
    const deltaA = targetA - baseA;
    const deltaB = targetB - baseB;
    let lo = 0;
    let hi = 1;
    for (let step = 0; step < 12; step += 1) {
      const mid = (lo + hi) * 0.5;
      if (isInLinearGamut(oklabToLinearRgb(targetL, baseA + deltaA * mid, baseB + deltaB * mid))) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    linear = oklabToLinearRgb(targetL, baseA + deltaA * lo, baseB + deltaB * lo);
  }

  return [
    linearToSrgb(linear[0]),
    linearToSrgb(linear[1]),
    linearToSrgb(linear[2]),
  ];
}

export function paperReaderMapDarkRGBColor(r, g, b, role = "content") {
  const cr = clampChannel(r);
  const cg = clampChannel(g);
  const cb = clampChannel(b);
  const isBackground = role === "background";
  const cacheKey = ((isBackground ? 1 : 0) << 24) | (cr << 16) | (cg << 8) | cb;

  const cached = darkColorCache.get(cacheKey);
  if (cached !== undefined) {
    return cached;
  }

  const [mr, mg, mb] = paperReaderMapDarkRGBTuple(cr, cg, cb, role);
  const hex = toHexColor(mr, mg, mb);

  if (darkColorCache.size >= DARK_COLOR_CACHE_LIMIT) {
    const oldestKey = darkColorCache.keys().next().value;
    if (oldestKey !== undefined) {
      darkColorCache.delete(oldestKey);
    }
  }
  darkColorCache.set(cacheKey, hex);
  return hex;
}

export function paperReaderMapDarkCSSColor(color, role = "content") {
  if (typeof color !== "string") {
    return color;
  }
  const value = color.trim();
  if (!value) {
    return color;
  }

  const hex6Match = /^#([0-9a-f]{6})$/i.exec(value);
  if (hex6Match) {
    const hex = hex6Match[1];
    return paperReaderMapDarkRGBColor(
      parseInt(hex.slice(0, 2), 16),
      parseInt(hex.slice(2, 4), 16),
      parseInt(hex.slice(4, 6), 16),
      role
    );
  }

  const hex3Match = /^#([0-9a-f]{3})$/i.exec(value);
  if (hex3Match) {
    const hex = hex3Match[1];
    return paperReaderMapDarkRGBColor(
      parseInt(hex[0] + hex[0], 16),
      parseInt(hex[1] + hex[1], 16),
      parseInt(hex[2] + hex[2], 16),
      role
    );
  }

  const rgbMatch = /^rgba?\(\s*([+-]?\d+(?:\.\d+)?)\s*,\s*([+-]?\d+(?:\.\d+)?)\s*,\s*([+-]?\d+(?:\.\d+)?)(?:\s*,\s*([+-]?(?:\d+\.?\d*|\.\d+)))?\s*\)$/i.exec(value);
  if (rgbMatch) {
    const r = Number(rgbMatch[1]);
    const g = Number(rgbMatch[2]);
    const b = Number(rgbMatch[3]);
    const alphaRaw = rgbMatch[4];
    if (alphaRaw !== undefined) {
      const [mr, mg, mb] = paperReaderMapDarkRGBTuple(r, g, b, role);
      return `rgba(${mr}, ${mg}, ${mb}, ${alphaRaw})`;
    }
    return paperReaderMapDarkRGBColor(r, g, b, role);
  }

  return color;
}
