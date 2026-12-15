// Shared by the WebView, static viewer and the Mac's bounded product lookup.
// Use the IKEA Measurements section's outer dimensions (cm), not title sizes or packaging.
const sg = 'https://www.ikea.com/sg/en/p/';
const invalidUrl = 'IKEA 공식 상품 링크를 입력해 주세요. 예시 https://www.ikea.com/sg/en/p/…';
const unavailable = '상품을 자동으로 확인할 수 없어요. 제품명과 치수를 직접 입력해 주세요.';

export function normalizeIkeaUrl(input) {
  const path = typeof input === 'string' ? input.trim().split(/[?#]/, 1)[0] : '';
  if (path.length > 360 || !/^https:\/\/www\.ikea\.com\/[a-z]{2}\/[a-z]{2}\/p\/[a-z0-9][a-z0-9-]*-s?\d{8}\/?$/.test(path)) {
    throw new Error(invalidUrl);
  }
  return path.endsWith('/') ? path : path + '/';
}

function articleNumber(url) {
  return url.slice(-9, -1).replace(/(\d{3})(\d{3})(\d{2})/, '$1.$2.$3');
}

export const ikeaExamples = []

function furnitureType(name) {
  const patterns = [
    ['sofa', /\b(sofas?|couch|loveseat)\b|소파/i],
    ['wardrobe', /\bwardrobes?\b|옷장/i],
    ['chair', /\b((arm)?chairs?|stools?)\b|의자/i],
    ['desk', /\bdesks?\b|책상/i],
    ['table', /\b(tables?|nightstands?)\b|테이블|식탁/i],
    ['bed', /\b((day|bunk)?beds?|bedframe)\b|침대/i],
    ['rug', /\b(rugs?|carpets?)\b|러그/i],
    ['cabinet', /\b(cabinets?|drawers|sideboards?|cupboards?|tv bench)\b|서랍장|수납장/i],
    ['shelf', /\b(shelf|shelving|shelves|bookcases?)\b|선반|책장/i],
  ];
  return patterns.find(([, re]) => re.test(name))?.[0] ?? 'other';
}

function cm(raw) {
  const m = typeof raw === 'string' && /^(\d+(?:[.,]\d+)?)\s*(mm|cm|m|in|")$/i.exec(raw.trim());
  if (!m) return null;
  const value = Number(m[1].replace(',', '.')) * ({ mm: 0.1, cm: 1, m: 100, in: 2.54, '"': 2.54 })[m[2].toLowerCase()];
  return value > 0 && value < 10000 ? Math.round(value * 100) / 100 : null;
}

export function parseIkeaHtml(html, input) {
  const url = normalizeIkeaUrl(input);
  const article = articleNumber(url);
  const json = html.match(/<script\b[^>]*\bid=["']pip-range-json-ld["'][^>]*>([\s\S]*?)<\/script>/i);
  let product;
  try { product = JSON.parse(json?.[1]); } catch { throw new Error(unavailable); }
  if (product?.['@type'] !== 'Product' || String(product.sku).replaceAll('.', '') !== article.replaceAll('.', '')) {
    throw new Error('링크와 상품 번호가 일치하지 않아요. IKEA 상품 페이지를 확인해 주세요.');
  }
  const name = typeof product.name === 'string' && product.name.trim();
  if (!name || name.length > 240 || /[<>]/.test(name)) throw new Error('제품명을 확인할 수 없어요. 직접 입력해 주세요.');
  const type = furnitureType(name);
  const rows = new Map();
  // Exact labels only. Seat depth, mattress width, package length and load ratings are not outer dimensions.
  const row = /__measurement-name["']>([^<>]+)<\/span>\s*<span [^>]*__measurement-value["']>([^<>]+)<\/span>/gi;
  for (const [, key, value] of html.matchAll(row)) rows.set(key.trim().toLowerCase(), cm(value));
  const diameter = rows.get('diameter');
  const width = cm(product.width) ?? rows.get('width') ?? diameter ?? null;
  const depth = cm(product.depth) ?? rows.get('depth') ?? rows.get('length') ?? diameter ?? null;
  const height = cm(product.height) ?? rows.get('height') ?? rows.get('max. height')
    ?? (type === 'rug' ? rows.get('thickness') : null) ?? null;
  return { name, type, width, depth, height, url, article, source: 'ikea' };
}

export async function lookupIkea(input, { signal, productPage } = {}) {
  signal?.throwIfAborted();
  const url = normalizeIkeaUrl(input);
  const known = ikeaExamples.find(item => item.article === articleNumber(url));
  if (known) return { ...known, url };
  if (productPage) {
    try {
      const text = await productPage(url);
      signal?.throwIfAborted();
      return parseIkeaHtml(text, url);
    } catch {
      signal?.throwIfAborted();
      throw new Error(unavailable);
    }
  }
  throw new Error(unavailable);
}
