import 'dart:convert';

import 'haikuo_runtime_html.dart';

/// 海阔二期（壳内一体化）的 QuickJS 垫片与驱动组装。
///
/// 一期运行时在 WebView 里跑规则；二期把声明式规则搬到安卓
/// QuickJS 桥（`JsBridge.evalRaw`）里直跑：原生全局已有海阔形状
/// 的同步 `fetch/request/get/post/pdfa/pdfh/pd/setResult`，本文件
/// 补上 WebView 运行时才有的那层 API（fetch 的 options 形态、
/// `$().lazyRule`、`getCryptoJS`、变量存储等），并把每次调用组装
/// 成一支完整脚本：存原生引用 → CryptoJS 工厂 → 垫片 → 本次
/// 全局（MY_URL 等）→ preRule → 规则脚本 → 结果信封回传。
///
/// 信封：垫片的 setResult 只记账，脚本尾统一经原生 setResult
/// 回传 `{__hkEnvelope:1, items, vars, lazy}`，Dart 侧拆封。

/// 从一期运行时 HTML 里抽出 CryptoJS 工厂原文（标记之间，含
/// `var CryptoJS = __cryptoJSFactory();` 与 `getCryptoJS()` 定义），
/// 保证二期与一期用同一份 CryptoJS 实现，不另抄一份。
String haikuoCryptoFactorySource() {
  const startFn = 'function __cryptoJSFactory()';
  const endMarker = '// __CRYPTOJS_FACTORY_END__';
  final start = haikuoRuntimeHtml.indexOf(startFn);
  final end = haikuoRuntimeHtml.indexOf(endMarker);
  if (start < 0 || end < 0 || end <= start) return '';
  return haikuoRuntimeHtml.substring(start, end).trim();
}

/// 海阔垫片（JS）：在原生全局之上补齐声明式规则常用 API。
///
/// 全部用赋值不用函数声明：原生全局（fetch/request/setResult…）
/// 必须先被驱动存进 `__HK_NATIVE`，函数声明会提升、抢在存档
/// 之前覆盖原生引用。垫片里出现的 `__HK_*` 都由驱动注入。
const String haikuoJsPrelude = r'''
// ---------- 基础别名与摘要钩子（CryptoJS 工厂的外部依赖） ----------
var window = globalThis;
function __hkHexToBytes(hex) {
  var clean = String(hex || '').replace(/[^0-9a-fA-F]/g, '');
  var out = [];
  for (var i = 0; i + 1 < clean.length; i += 2) out.push(parseInt(clean.substr(i, 2), 16));
  return out;
}
function __hkBytesToHex(bytes) {
  var s = '';
  for (var i = 0; i < bytes.length; i++) {
    var h = (bytes[i] & 255).toString(16);
    s += h.length < 2 ? '0' + h : h;
  }
  return s;
}
function __hkSha1(bytes) {
  var H = [0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0];
  var ml = bytes.length;
  var bitLenHi = Math.floor(ml / 0x20000000), bitLenLo = (ml << 3) >>> 0;
  var data = bytes.slice();
  data.push(0x80);
  while (data.length % 64 !== 56) data.push(0);
  data.push((bitLenHi >>> 24) & 255, (bitLenHi >>> 16) & 255, (bitLenHi >>> 8) & 255, bitLenHi & 255,
            (bitLenLo >>> 24) & 255, (bitLenLo >>> 16) & 255, (bitLenLo >>> 8) & 255, bitLenLo & 255);
  var W = new Array(80);
  function rol(x, n) { return ((x << n) | (x >>> (32 - n))) | 0; }
  for (var off = 0; off < data.length; off += 64) {
    for (var t = 0; t < 16; t++) {
      W[t] = ((data[off + t * 4] << 24) | (data[off + t * 4 + 1] << 16) |
              (data[off + t * 4 + 2] << 8) | data[off + t * 4 + 3]) | 0;
    }
    for (var t2 = 16; t2 < 80; t2++) W[t2] = rol(W[t2 - 3] ^ W[t2 - 8] ^ W[t2 - 14] ^ W[t2 - 16], 1);
    var a = H[0], b = H[1], c = H[2], d = H[3], e = H[4];
    for (var i = 0; i < 80; i++) {
      var f, k;
      if (i < 20) { f = (b & c) | (~b & d); k = 0x5A827999; }
      else if (i < 40) { f = b ^ c ^ d; k = 0x6ED9EBA1; }
      else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8F1BBCDC; }
      else { f = b ^ c ^ d; k = 0xCA62C1D6; }
      var tmp = (rol(a, 5) + f + e + k + W[i]) | 0;
      e = d; d = c; c = rol(b, 30); b = a; a = tmp;
    }
    H[0] = (H[0] + a) | 0; H[1] = (H[1] + b) | 0; H[2] = (H[2] + c) | 0;
    H[3] = (H[3] + d) | 0; H[4] = (H[4] + e) | 0;
  }
  var out = [];
  for (var j = 0; j < 5; j++) {
    out.push((H[j] >>> 24) & 255, (H[j] >>> 16) & 255, (H[j] >>> 8) & 255, H[j] & 255);
  }
  return out;
}
var __hkSha256K = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
];
function __hkSha256(bytes) {
  var H = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];
  var ml = bytes.length;
  var bitLenHi = Math.floor(ml / 0x20000000), bitLenLo = (ml << 3) >>> 0;
  var data = bytes.slice();
  data.push(0x80);
  while (data.length % 64 !== 56) data.push(0);
  data.push((bitLenHi >>> 24) & 255, (bitLenHi >>> 16) & 255, (bitLenHi >>> 8) & 255, bitLenHi & 255,
            (bitLenLo >>> 24) & 255, (bitLenLo >>> 16) & 255, (bitLenLo >>> 8) & 255, bitLenLo & 255);
  var W = new Array(64);
  function rr(x, n) { return ((x >>> n) | (x << (32 - n))) | 0; }
  for (var off = 0; off < data.length; off += 64) {
    for (var t = 0; t < 16; t++) {
      W[t] = ((data[off + t * 4] << 24) | (data[off + t * 4 + 1] << 16) |
              (data[off + t * 4 + 2] << 8) | data[off + t * 4 + 3]) | 0;
    }
    for (var t2 = 16; t2 < 64; t2++) {
      var s0 = rr(W[t2 - 15], 7) ^ rr(W[t2 - 15], 18) ^ (W[t2 - 15] >>> 3);
      var s1 = rr(W[t2 - 2], 17) ^ rr(W[t2 - 2], 19) ^ (W[t2 - 2] >>> 10);
      W[t2] = (W[t2 - 16] + s0 + W[t2 - 7] + s1) | 0;
    }
    var a = H[0], b = H[1], c = H[2], d = H[3], e = H[4], f = H[5], g = H[6], h = H[7];
    for (var i = 0; i < 64; i++) {
      var S1 = rr(e, 6) ^ rr(e, 11) ^ rr(e, 25);
      var ch = (e & f) ^ (~e & g);
      var t1 = (h + S1 + ch + __hkSha256K[i] + W[i]) | 0;
      var S0 = rr(a, 2) ^ rr(a, 13) ^ rr(a, 22);
      var mj = (a & b) ^ (a & c) ^ (b & c);
      var t2 = (S0 + mj) | 0;
      h = g; g = f; f = e; e = (d + t1) | 0; d = c; c = b; b = a; a = (t1 + t2) | 0;
    }
    H[0] = (H[0] + a) | 0; H[1] = (H[1] + b) | 0; H[2] = (H[2] + c) | 0; H[3] = (H[3] + d) | 0;
    H[4] = (H[4] + e) | 0; H[5] = (H[5] + f) | 0; H[6] = (H[6] + g) | 0; H[7] = (H[7] + h) | 0;
  }
  var out = [];
  for (var j = 0; j < 8; j++) {
    out.push((H[j] >>> 24) & 255, (H[j] >>> 16) & 255, (H[j] >>> 8) & 255, H[j] & 255);
  }
  return out;
}
var __hkSha512K = [
  '428a2f98d728ae22', '7137449123ef65cd', 'b5c0fbcfec4d3b2f', 'e9b5dba58189dbbc',
  '3956c25bf348b538', '59f111f1b605d019', '923f82a4af194f9b', 'ab1c5ed5da6d8118',
  'd807aa98a3030242', '12835b0145706fbe', '243185be4ee4b28c', '550c7dc3d5ffb4e2',
  '72be5d74f27b896f', '80deb1fe3b1696b1', '9bdc06a725c71235', 'c19bf174cf692694',
  'e49b69c16ef14ad2', 'efbe4786384f25e3', '0fc19dc68b8cd5b5', '240ca1cc77ac9c65',
  '2de92c6f592b0275', '4a7484aa6ea6e483', '5cb0a9dcbd41fbd4', '76f988da831153b5',
  '983e5152ee66dfab', 'a831c66d2db43210', 'b00327c898fb213f', 'bf597fc7beef0ee4',
  'c6e00bf33da88fc2', 'd5a79147930aa725', '06ca6351e003826f', '142929670a0e6e70',
  '27b70a8546d22ffc', '2e1b21385c26c926', '4d2c6dfc5ac42aed', '53380d139d95b3df',
  '650a73548baf63de', '766a0abb3c77b2a8', '81c2c92e47edaee6', '92722c851482353b',
  'a2bfe8a14cf10364', 'a81a664bbc423001', 'c24b8b70d0f89791', 'c76c51a30654be30',
  'd192e819d6ef5218', 'd69906245565a910', 'f40e35855771202a', '106aa07032bbd1b8',
  '19a4c116b8d2d0c8', '1e376c085141ab53', '2748774cdf8eeb99', '34b0bcb5e19b48a8',
  '391c0cb3c5c95a63', '4ed8aa4ae3418acb', '5b9cca4f7763e373', '682e6ff3d6b2b8a3',
  '748f82ee5defb2fc', '78a5636f43172f60', '84c87814a1f0ab72', '8cc702081a6439ec',
  '90befffa23631e28', 'a4506cebde82bde9', 'bef9a3f7b2c67915', 'c67178f2e372532b',
  'ca273eceea26619c', 'd186b8c721c0c207', 'eada7dd6cde0eb1e', 'f57d4f7fee6ed178',
  '06f067aa72176fba', '0a637dc5a2c898a6', '113f9804bef90dae', '1b710b35131c471b',
  '28db77f523047d84', '32caab7b40c72493', '3c9ebe0a15c9bebc', '431d67c49c100d4c',
  '4cc5d4becb3e42b6', '597f299cfc657e2a', '5fcb6fab3ad6faec', '6c44198c4a475817'
].map(function (h) { return BigInt('0x' + h); });
function __hkSha512(bytes) {
  if (typeof BigInt === 'undefined') return [];
  var M = (BigInt(1) << BigInt(64)) - BigInt(1);
  function rr(x, n) { n = BigInt(n); return ((x >> n) | (x << (BigInt(64) - n))) & M; }
  var H = [
    '6a09e667f3bcc908', 'bb67ae8584caa73b', '3c6ef372fe94f82b', 'a54ff53a5f1d36f1',
    '510e527fade682d1', '9b05688c2b3e6c1f', '1f83d9abfb41bd6b', '5be0cd19137e2179'
  ].map(function (h) { return BigInt('0x' + h); });
  var ml = bytes.length;
  var data = bytes.slice();
  data.push(0x80);
  while (data.length % 128 !== 112) data.push(0);
  var bitLen = BigInt(ml) * BigInt(8);
  for (var i = 15; i >= 0; i--) { data.push(Number((bitLen >> BigInt(i * 8)) & BigInt(255))); }
  var W = new Array(80);
  for (var off = 0; off < data.length; off += 128) {
    for (var t = 0; t < 16; t++) {
      var v = BigInt(0);
      for (var b = 0; b < 8; b++) v = (v << BigInt(8)) | BigInt(data[off + t * 8 + b]);
      W[t] = v;
    }
    for (var t2 = 16; t2 < 80; t2++) {
      var s0 = rr(W[t2 - 15], 1) ^ rr(W[t2 - 15], 8) ^ (W[t2 - 15] >> BigInt(7));
      var s1 = rr(W[t2 - 2], 19) ^ rr(W[t2 - 2], 61) ^ (W[t2 - 2] >> BigInt(6));
      W[t2] = (W[t2 - 16] + s0 + W[t2 - 7] + s1) & M;
    }
    var a = H[0], b2 = H[1], c = H[2], d = H[3], e = H[4], f = H[5], g = H[6], h = H[7];
    for (var i2 = 0; i2 < 80; i2++) {
      var S1 = rr(e, 28) ^ rr(e, 34) ^ rr(e, 39);
      var ch = (e & f) ^ ((~e & M) & g);
      var t1 = (h + S1 + ch + __hkSha512K[i2] + W[i2]) & M;
      var S0 = rr(a, 28) ^ rr(a, 34) ^ rr(a, 39);
      var mj = (a & b2) ^ (a & c) ^ (b2 & c);
      var t2b = (S0 + mj) & M;
      h = g; g = f; f = e; e = (d + t1) & M; d = c; c = b2; b2 = a; a = (t1 + t2b) & M;
    }
    H[0] = (H[0] + a) & M; H[1] = (H[1] + b2) & M; H[2] = (H[2] + c) & M; H[3] = (H[3] + d) & M;
    H[4] = (H[4] + e) & M; H[5] = (H[5] + f) & M; H[6] = (H[6] + g) & M; H[7] = (H[7] + h) & M;
  }
  var out = [];
  for (var j = 0; j < 8; j++) {
    for (var b3 = 7; b3 >= 0; b3--) out.push(Number((H[j] >> BigInt(b3 * 8)) & BigInt(255)));
  }
  return out;
}
function __hkHashBytes(op, bytes) {
  if (op === 'sha1') return __hkSha1(bytes);
  if (op === 'sha256') return __hkSha256(bytes);
  if (op === 'sha512') return __hkSha512(bytes);
  return [];
}
function __hkHmacBytes(op, keyBytes, msgBytes) {
  var blockSize = op === 'sha512' ? 128 : 64;
  var key = keyBytes.slice();
  if (key.length > blockSize) key = __hkHashBytes(op, key);
  while (key.length < blockSize) key.push(0);
  var ipad = [], opad = [];
  for (var i = 0; i < blockSize; i++) { ipad.push(key[i] ^ 0x36); opad.push(key[i] ^ 0x5c); }
  var inner = __hkHashBytes(op, ipad.concat(msgBytes));
  return __hkHashBytes(op, opad.concat(inner));
}
globalThis.__haikuoHash = function (op, hexText, isHex) {
  var bytes = isHex ? __hkHexToBytes(hexText) : __hkHexToBytes(__hkBytesToHex(String(hexText || '').split('').map(function (c) { return c.charCodeAt(0) & 255; })));
  if (op === 'md5') return '';
  return __hkBytesToHex(__hkHashBytes(op, bytes));
};
globalThis.__haikuoHmac = function (op, keyHex, msgHex) {
  if (op === 'md5') return '';
  return __hkBytesToHex(__hkHmacBytes(op, __hkHexToBytes(keyHex), __hkHexToBytes(msgHex)));
};
globalThis.__haikuoPbkdf2 = function (pwHex, saltHex, iterations, keyBytes, hash) {
  var op = hash || 'sha1';
  if (op === 'md5') return '';
  var pw = __hkHexToBytes(pwHex), salt = __hkHexToBytes(saltHex);
  var out = [];
  var block = 1;
  while (out.length < keyBytes) {
    var msg = salt.concat([(block >>> 24) & 255, (block >>> 16) & 255, (block >>> 8) & 255, block & 255]);
    var u = __hkHmacBytes(op, pw, msg);
    var t = u.slice();
    for (var i = 1; i < iterations; i++) {
      u = __hkHmacBytes(op, pw, u);
      for (var j = 0; j < t.length; j++) t[j] ^= u[j];
    }
    out = out.concat(t);
    block++;
  }
  return __hkBytesToHex(out.slice(0, keyBytes));
};

// ---------- 结果记账（原生 setResult 由驱动在尾部统一回传信封） ----------
var __HK_RESULT = undefined;
var __HK_RESULT_SET = false;
function __hkUnpackItems(items) {
  if (items && !Array.isArray(items) && Array.isArray(items.data)) return items.data;
  return items;
}
setResult = function (items) { __HK_RESULT_SET = true; __HK_RESULT = __hkUnpackItems(items); };
setHomeResult = setResult;
setSearchResult = setResult;
addResult = function (items) {
  var list = __hkUnpackItems(items);
  if (!Array.isArray(list)) list = list ? [list] : [];
  if (!__HK_RESULT_SET || !Array.isArray(__HK_RESULT)) { __HK_RESULT = list; __HK_RESULT_SET = true; }
  else __HK_RESULT = __HK_RESULT.concat(list);
};
setPreResult = function (items) { __HK_PRE_RESULT = __hkUnpackItems(items); };
setPage = function () {};
refreshPage = function () {};

// ---------- 网络：fetch/request 补齐海阔形态（原生只回正文） ----------
function __hkMergeHeaders(headers) {
  var out = {};
  if (headers && typeof headers === 'object') {
    for (var k in headers) { if (Object.prototype.hasOwnProperty.call(headers, k)) out[k] = headers[k]; }
  }
  if (typeof __HK_UA !== 'undefined' && __HK_UA) {
    var hasUa = false;
    for (var k2 in out) { if (k2.toLowerCase() === 'user-agent') { hasUa = true; break; } }
    if (!hasUa) out['User-Agent'] = __HK_UA;
  }
  return out;
}
function __hkSubstituteFetchUrl(url) {
  // 与一期 substituteTemplates 同口径的常用部分：模板占位在
  // fetch 时按当前分类/页码代入（分段形态的 MY_URL 不走这里）。
  var out = String(url || '');
  if (/^(hiker|js|data|file|blob):/i.test(out)) return out;
  var ctx = (typeof __HK_CTX !== 'undefined' && __HK_CTX) || {};
  var page = Number(ctx.page || 1) || 1;
  var fp = /\[firstPage=([^\]]*)\]/.exec(out);
  if (fp) {
    if (page === 1) out = fp[1];
    else out = out.replace(/\[firstPage=[^\]]*\]/, '');
  }
  out = out.replace(/fypage@(-?\d+)@\*(-?\d+)@/g, function (m, s, st) { return String(Number(s) + (page - 1) * Number(st)); });
  out = out.replace(/fypage@(-?\d+)(?!@)/g, function (m, off) { return String(page + Number(off)); });
  out = out.replace(/\bfypage\b/g, String(page));
  out = out.replace(/\bfyclass\b/g, String(ctx.cls || ''));
  out = out.replace(/\bfyarea\b/g, '');
  out = out.replace(/\bfyyear\b/g, '');
  out = out.replace(/\bfysort\b/g, '');
  out = out.replace(/fyAll/g, String(ctx.cls || ''));
  out = out.replace(/%%/g, '**');
  if (out.indexOf('**') >= 0) out = out.split('**').join(String(ctx.keyword || ''));
  return out;
}
function __hkRequest(url, options) {
  options = options || {};
  var target = typeof url === 'object' && url !== null ? String(url.url || '') : String(url || '');
  if (typeof url === 'object' && url !== null) {
    options = Object.assign({}, url, options);
    if (options.url) target = String(options.url);
  }
  target = __hkSubstituteFetchUrl(target);
  var body = __HK_NATIVE.request({
    url: target,
    method: String(options.method || 'GET').toUpperCase(),
    headers: __hkMergeHeaders(options.headers || {}),
    body: options.body == null ? '' : String(options.body)
  });
  if (options.withHeaders) {
    // 原生请求层不回响应头：如实给空头表，只带正文（与 idj 运行时
    // 同一已知差异，规则按 body 取数不受影响）。
    return JSON.stringify({ body: body, headers: {} });
  }
  return body;
}
fetch = function (url, options) {
  if (options && typeof options === 'object') return __hkRequest(url, options);
  return __HK_NATIVE.fetch(__hkSubstituteFetchUrl(String(url || '')));
};
fetchPC = fetch;
request = function (url, options) { return __hkRequest(url, options || {}); };
get = function (url, headers) { return __hkRequest(url, { method: 'GET', headers: headers || {} }); };
post = function (url, body, options) {
  var headers = {};
  if (options && typeof options === 'object') {
    headers = options.headers || options;
  }
  return __hkRequest(url, { method: 'POST', headers: headers, body: body == null ? '' : String(body) });
};

// ---------- 变量存储（会话级，信封回传 Dart 持久化） ----------
if (typeof __HK_VARS !== 'object' || __HK_VARS === null) var __HK_VARS = {};
getVar = function (key, fallback) {
  var k = String(key);
  if (Object.prototype.hasOwnProperty.call(__HK_VARS, k)) return __HK_VARS[k];
  return fallback === undefined ? '' : fallback;
};
putVar = function (key, value) {
  if (key !== null && typeof key === 'object') {
    if (typeof key.key === 'string') putVar(key.key, key.value);
    return;
  }
  __HK_VARS[String(key)] = value == null ? '' : String(value);
};
clearVar = function (key) {
  if (key === undefined || key === null || key === '') __HK_VARS = {};
  else delete __HK_VARS[String(key)];
};
getMyVar = getVar;
putMyVar = putVar;
var storage0 = {};
try {
  var __hkStored0 = __HK_VARS['__hk_storage0__'];
  if (typeof __hkStored0 === 'string' && __hkStored0) storage0 = JSON.parse(__hkStored0) || {};
} catch (e) { storage0 = {}; }

// ---------- 杂项 ----------
var __HK_TOASTS = [];
toast = function (text) { __HK_TOASTS.push(String(text == null ? '' : text)); };
copy = function () {};

// 批量取页（与一期运行时同语义）：tasks=[{url, options}]，
// 逐个同步取、失败给空串，结果按序回数组。壳内桥是同步请求，
// 顺序执行语义等价，只是没有并发加速——降级不报错。
batchFetch = function (tasks) {
  var out = [];
  var list = Array.isArray(tasks) ? tasks : [];
  for (var i = 0; i < list.length; i++) {
    var task = list[i] || {};
    try { out.push(fetch(task.url, task.options || task)); }
    catch (e) { out.push(''); }
  }
  return out;
};
bf = batchFetch;

// 全局哈希（海阔常见写法）：走 CryptoJS 工厂的纯 JS 实现。
md5 = function (text) {
  try { return CryptoJS.MD5(String(text == null ? '' : text)).toString(); }
  catch (e) { return ''; }
};
sha1 = function (text) {
  try { return CryptoJS.SHA1(String(text == null ? '' : text)).toString(); }
  catch (e) { return ''; }
};
sha256 = function (text) {
  try { return CryptoJS.SHA256(String(text == null ? '' : text)).toString(); }
  catch (e) { return ''; }
};
function __hkSerializeArg(arg) {
  if (typeof arg === 'function') return String(arg);
  if (arg === undefined) return 'undefined';
  try {
    var s = JSON.stringify(arg);
    return s === undefined ? JSON.stringify(String(arg)) : s;
  } catch (e) { return JSON.stringify(String(arg)); }
}
function __hkRegisterLazy(fn, args, base) {
  if (typeof fn !== 'function') return 'hiker://empty';
  var list = (args || []).slice();
  if (!list.length) list.push(base);
  else if (list[0] === undefined) list[0] = base;
  return String(base || '') + '@lazyRule=.js:(' + String(fn) + ')(' +
    list.map(__hkSerializeArg).join(',') + ')';
}
function __hkB64Encode(text) {
  var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  var bytes = [];
  var s = String(text == null ? '' : text);
  for (var i = 0; i < s.length; i++) {
    var c = s.charCodeAt(i);
    if (c < 0x80) bytes.push(c);
    else if (c < 0x800) bytes.push(0xC0 | (c >> 6), 0x80 | (c & 63));
    else bytes.push(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
  }
  var out = '';
  for (var j = 0; j < bytes.length; j += 3) {
    var b0 = bytes[j], b1 = j + 1 < bytes.length ? bytes[j + 1] : 0, b2 = j + 2 < bytes.length ? bytes[j + 2] : 0;
    out += chars.charAt(b0 >> 2);
    out += chars.charAt(((b0 & 3) << 4) | (b1 >> 4));
    out += j + 1 < bytes.length ? chars.charAt(((b1 & 15) << 2) | (b2 >> 6)) : '=';
    out += j + 2 < bytes.length ? chars.charAt(b2 & 63) : '=';
  }
  return out;
}
function __hkB64Decode(text) {
  var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  var clean = String(text == null ? '' : text).replace(/[^A-Za-z0-9+/=]/g, '');
  var bytes = [];
  for (var i = 0; i + 3 < clean.length + 1 && i < clean.length; i += 4) {
    var e0 = chars.indexOf(clean.charAt(i)), e1 = chars.indexOf(clean.charAt(i + 1));
    var e2 = clean.charAt(i + 2) === '=' ? 0 : chars.indexOf(clean.charAt(i + 2));
    var e3 = clean.charAt(i + 3) === '=' ? 0 : chars.indexOf(clean.charAt(i + 3));
    if (e0 < 0 || e1 < 0) break;
    bytes.push((e0 << 2) | (e1 >> 4));
    if (clean.charAt(i + 2) !== '=') bytes.push(((e1 & 15) << 4) | (e2 >> 2));
    if (clean.charAt(i + 3) !== '=') bytes.push(((e2 & 3) << 6) | e3);
  }
  var out = '';
  for (var j = 0; j < bytes.length; j++) {
    var b = bytes[j];
    if (b < 0x80) out += String.fromCharCode(b);
    else if (b >= 0xC0 && j + 1 < bytes.length) { out += String.fromCharCode(((b & 31) << 6) | (bytes[j + 1] & 63)); j++; }
    else if (b >= 0xE0 && j + 2 < bytes.length) { out += String.fromCharCode(((b & 15) << 12) | ((bytes[j + 1] & 63) << 6) | (bytes[j + 2] & 63)); j += 2; }
  }
  return out;
}

// ---------- $ 工具箱（常用子集） ----------
var $ = function (selector, headers) {
  var base = typeof selector === 'string' ? selector : '';
  var chain = Object.create($);
  chain.rule = function (fn) { return base + '@rule=.js:(' + String(fn) + ')()'; };
  chain.lazyRule = function (fn) {
    return __hkRegisterLazy(fn, Array.prototype.slice.call(arguments, 1), base);
  };
  chain.image = function (fn) {
    var args = [];
    for (var i = 1; i < arguments.length; i++) args.push(__hkSerializeArg(arguments[i]));
    if (!args.length) args.push('input');
    return base + '@headers=' + JSON.stringify(headers || {}) + '@js=(' + String(fn) + ')(' + args.join(',') + ')';
  };
  chain.x5Rule = function (fn) { return 'javascript:(' + String(fn) + ')()'; };
  return chain;
};
$.lazyRule = function (fn) {
  return __hkRegisterLazy(fn, Array.prototype.slice.call(arguments, 1), '');
};
$.toString = function (fn) {
  if (typeof fn !== 'function') return String(fn);
  var args = [];
  for (var i = 1; i < arguments.length; i++) args.push(__hkSerializeArg(arguments[i]));
  return '(' + String(fn) + ')(' + args.join(',') + ')';
};
$.parse = function (text) { return JSON.parse(text); };
$.stringify = function (value) { return JSON.stringify(value); };
$.base64Encode = __hkB64Encode;
$.base64Decode = __hkB64Decode;
$.random = function (n) { return Math.floor(Math.random() * (n || 1000)); };
$.log = function () { try { log.apply(null, arguments); } catch (e) {} return arguments[0]; };
$.type = function (value) {
  if (value === null) return 'null';
  if (value === undefined) return 'undefined';
  var tag = Object.prototype.toString.call(value);
  var m = /^\[object (\w+)\]$/.exec(tag);
  return m ? m[1].toLowerCase() : typeof value;
};
$.exports = {};
$.importParam = '';
$.require = function (path) {
  var code = __HK_NATIVE.fetch(__hkSubstituteFetchUrl(String(path || '')));
  var prev = $.exports;
  $.exports = {};
  try { (0, eval)(String(code || '')); } finally { var out = $.exports; $.exports = prev; }
  return out;
};
''';

/// 组装一次规则求值的完整脚本。
///
/// [op] 只用于失败归因，不进脚本。普通形态跑 [mainScript]
/// （已剥 `js:` 前缀的规则脚本）；[lazyCode] 非空时进 lazy 形态：
/// 以 [lazyInput] 为全局 `input` 求值该段代码、结果走信封 `lazy` 字段。
String buildHaikuoEvalScript({
  required String cryptoFactorySource,
  required Map<String, dynamic> vars,
  required String myUrl,
  required int page,
  required String cls,
  String keyword = '',
  required Map<String, dynamic> rule,
  String ua = '',
  String preRule = '',
  String mainScript = '',
  String lazyCode = '',
  String lazyInput = '',
}) {
  final buffer = StringBuffer()
    ..writeln('var __HK_NATIVE = { setResult: setResult, fetch: fetch, '
        'request: request, pdfa: pdfa, pdfh: pdfh, pd: pd };')
    ..writeln('var __HK_VARS = ${jsonEncode(vars)};')
    ..writeln('var __HK_UA = ${jsonEncode(ua)};')
    ..writeln('var __HK_CTX = { cls: ${jsonEncode(cls)}, '
        'page: $page, keyword: ${jsonEncode(keyword)} };');
  if (cryptoFactorySource.isNotEmpty) {
    buffer.writeln(cryptoFactorySource);
  }
  buffer
    ..writeln(haikuoJsPrelude)
    ..writeln('var MY_URL = ${jsonEncode(myUrl)};')
    ..writeln('var MY_PAGE = $page;')
    ..writeln('var MY_KEYWORD = ${jsonEncode(keyword)};')
    ..writeln('var MY_RULE = ${jsonEncode(rule)};')
    ..writeln('var fyclass = ${jsonEncode(cls)};')
    ..writeln('var fyarea = "";')
    ..writeln('var fyyear = "";')
    ..writeln('var fysort = "";');
  final pre = stripHaikuoJsPrefix(preRule);
  if (pre.isNotEmpty) buffer.writeln(pre);
  if (lazyCode.isNotEmpty) {
    buffer
      ..writeln('var input = ${jsonEncode(lazyInput)};')
      ..writeln('var __HK_LAZY_SET = false;')
      ..writeln('var __HK_LAZY_VALUE = undefined;')
      ..writeln('try { __HK_LAZY_VALUE = (0, eval)(${jsonEncode(lazyCode)}); '
          '__HK_LAZY_SET = true; } catch (e) { '
          'throw new Error("lazy 解析失败：" + e); }');
  } else {
    buffer.writeln(stripHaikuoJsPrefix(mainScript));
  }
  buffer.writeln(r'''
;(function () {
  try { __HK_VARS['__hk_storage0__'] = JSON.stringify(storage0); } catch (e) {}
  var env = { __hkEnvelope: 1, vars: __HK_VARS };
  if (typeof __HK_RESULT_SET !== 'undefined' && __HK_RESULT_SET) env.items = __HK_RESULT;
  if (typeof __HK_LAZY_SET !== 'undefined' && __HK_LAZY_SET) env.lazy = __HK_LAZY_VALUE;
  __HK_NATIVE.setResult(env);
})();''');
  return buffer.toString();
}

/// 剥规则脚本的 `js:` 前缀（脚本字段以 `js:` 开头是海阔的
/// JS 形态标记）；不是 JS 形态（选择器链等）原样返回，由
/// 能力探针/调用方判定。
String stripHaikuoJsPrefix(String script) {
  var text = script.trim();
  if (text.startsWith('js:')) text = text.substring(3).trimLeft();
  return text;
}

/// 是不是 JS 形态脚本：以 `js:` 开头，或明显是 JS 代码
/// （含 setResult/fetch/var 等关键字）。空串回 false。
bool haikuoIsJsScript(String script) {
  final text = script.trim();
  if (text.isEmpty) return false;
  if (text.startsWith('js:')) return true;
  return RegExp(
    r'\b(setResult|setHomeResult|fetch|var |let |const |function|eval|require)\b',
  ).hasMatch(text);
}
