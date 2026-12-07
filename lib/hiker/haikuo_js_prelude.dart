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
var __hkMd5K = [
  0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
  0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
  0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
  0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
  0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
  0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
  0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
  0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391
];
var __hkMd5S = [
  7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
  5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
  4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
  6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21
];
function __hkMd5(bytes) {
  function rl(x, c) { return ((x << c) | (x >>> (32 - c))) | 0; }
  var ml = bytes.length;
  var data = bytes.slice();
  data.push(0x80);
  while (data.length % 64 !== 56) data.push(0);
  var bitLen = ml * 8;
  for (var i = 0; i < 8; i++) { data.push(bitLen & 255); bitLen = Math.floor(bitLen / 256); }
  var a0 = 0x67452301, b0 = 0xefcdab89, c0 = 0x98badcfe, d0 = 0x10325476;
  for (var off = 0; off < data.length; off += 64) {
    var M = new Array(16);
    for (var t = 0; t < 16; t++) {
      M[t] = (data[off + t * 4] | (data[off + t * 4 + 1] << 8) |
              (data[off + t * 4 + 2] << 16) | (data[off + t * 4 + 3] << 24)) | 0;
    }
    var A = a0, B = b0, C = c0, D = d0;
    for (var j = 0; j < 64; j++) {
      var F, g;
      if (j < 16) { F = (B & C) | (~B & D); g = j; }
      else if (j < 32) { F = (D & B) | (~D & C); g = (5 * j + 1) % 16; }
      else if (j < 48) { F = B ^ C ^ D; g = (3 * j + 5) % 16; }
      else { F = C ^ (B | ~D); g = (7 * j) % 16; }
      F = (F + A + __hkMd5K[j] + M[g]) | 0;
      A = D; D = C; C = B;
      B = (B + rl(F, __hkMd5S[j])) | 0;
    }
    a0 = (a0 + A) | 0; b0 = (b0 + B) | 0; c0 = (c0 + C) | 0; d0 = (d0 + D) | 0;
  }
  var out = [];
  var words = [a0, b0, c0, d0];
  for (var w = 0; w < 4; w++) {
    out.push(words[w] & 255, (words[w] >>> 8) & 255, (words[w] >>> 16) & 255, (words[w] >>> 24) & 255);
  }
  return out;
}
function __hkHashBytes(op, bytes) {
  if (op === 'md5') return __hkMd5(bytes);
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
  return __hkBytesToHex(__hkHashBytes(op, bytes));
};
globalThis.__haikuoHmac = function (op, keyHex, msgHex) {
  return __hkBytesToHex(__hkHmacBytes(op, __hkHexToBytes(keyHex), __hkHexToBytes(msgHex)));
};
globalThis.__haikuoPbkdf2 = function (pwHex, saltHex, iterations, keyBytes, hash) {
  var op = hash || 'sha1';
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
refresh = refreshPage;

// ---------- 列表变更族（承接面补齐批，按他家 worker 源码口径） ----------
// 他家 updateItem/addItemAfter/deleteItem/findItem 等直接改「当前
// 列表」——非 lazy 时就是 setResult 记下的结果行；行身份是
// extra.id（extra 为 JSON 字符串时先解开）。样例整库的倒计时/备注
// 流程全靠这一族（sleep 后 updateItem 改行），此前我方整族缺失、
// 首页环在 sleep 之后还要再断一处。逐项同口径：updateItem 合并
// patch 且保住原 extra.id、找不到 id 静默不动；插入后总量上限
// 1200（超限抛错）；updateItems 上限 300（超限抛错）；deleteItem
// 吃单个或数组、删全部命中行；cls 系按 extra.cls 空格分词匹配。
function __hkRowExtras(row) {
  if (!row || typeof row !== 'object') return {};
  var ex = row.extra;
  if (typeof ex === 'string') {
    try {
      var parsed = JSON.parse(ex);
      return parsed && typeof parsed === 'object' ? parsed : {};
    } catch (e) { return {}; }
  }
  return ex && typeof ex === 'object' ? ex : {};
}
function __hkRowMatchesId(row, id) {
  var rid = __hkRowExtras(row).id;
  return rid !== undefined && rid !== null && String(rid) === String(id);
}
function __hkActiveRows() {
  return __HK_RESULT_SET && Array.isArray(__HK_RESULT) ? __HK_RESULT : null;
}
updateItem = function (id, patch) {
  if (id && typeof id === 'object') {
    patch = id;
    id = __hkRowExtras(patch).id;
  }
  var rows = __hkActiveRows();
  if (id === undefined || id === null || !patch ||
      typeof patch !== 'object' || !rows) return;
  for (var i = 0; i < rows.length; i++) {
    if (!__hkRowMatchesId(rows[i], id)) continue;
    var row = rows[i];
    var merged = {};
    for (var k in row) merged[k] = row[k];
    for (var k2 in patch) merged[k2] = patch[k2];
    var ex = __hkRowExtras(row);
    var pex = __hkRowExtras(patch);
    var newEx = {};
    for (var k3 in ex) newEx[k3] = ex[k3];
    for (var k4 in pex) newEx[k4] = pex[k4];
    newEx.id = ex.id;
    merged.extra = newEx;
    rows[i] = merged;
    return;
  }
};
function __hkInsertItems(id, value, after) {
  var rows = __hkActiveRows();
  if (!rows) return;
  var index = -1;
  for (var i = 0; i < rows.length; i++) {
    if (__hkRowMatchesId(rows[i], id)) { index = i; break; }
  }
  if (index < 0) return;
  var entries = (Array.isArray(value) ? value : [value]).filter(
      function (r) { return r && typeof r === 'object' && !Array.isArray(r); });
  if (!entries.length) return;
  if (rows.length + entries.length > 1200) {
    throw new Error('列表条目超过上限 1200');
  }
  var at = index + (after ? 1 : 0);
  rows.splice.apply(rows, [at, 0].concat(entries));
}
addItemAfter = function (id, value) { __hkInsertItems(id, value, true); };
addItemBefore = function (id, value) { __hkInsertItems(id, value, false); };
function __hkRemoveItems(pred) {
  var rows = __hkActiveRows();
  if (!rows) return;
  for (var i = rows.length - 1; i >= 0; i--) {
    if (pred(rows[i])) rows.splice(i, 1);
  }
}
deleteItem = function (id) {
  var ids = Array.isArray(id) ? id : [id];
  __hkRemoveItems(function (row) {
    return ids.some(function (v) { return __hkRowMatchesId(row, v); });
  });
};
deleteItemByCls = function (cls) {
  __hkRemoveItems(function (row) {
    return typeof cls === 'string' &&
        String(__hkRowExtras(row).cls || '').split(/\s+/).indexOf(cls) >= 0;
  });
};
findItem = function (id) {
  var rows = __hkActiveRows();
  if (!rows) return undefined;
  for (var i = 0; i < rows.length; i++) {
    if (__hkRowMatchesId(rows[i], id)) return rows[i];
  }
  return undefined;
};
findItemsByCls = function (cls) {
  var rows = __hkActiveRows();
  if (!rows || typeof cls !== 'string') return [];
  return rows.filter(function (row) {
    return String(__hkRowExtras(row).cls || '').split(/\s+/).indexOf(cls) >= 0;
  });
};
updateItems = function (entries) {
  if (!Array.isArray(entries)) return;
  if (entries.length > 300) throw new Error('updateItems 条目超过上限 300');
  for (var i = 0; i < entries.length; i++) updateItem(entries[i]);
};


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
  out = out.replace(/\bfyarea\b/g, String(ctx.area || ''));
  out = out.replace(/\bfyyear\b/g, String(ctx.year || ''));
  out = out.replace(/\bfysort\b/g, String(ctx.sort || ''));
  out = out.replace(/fyAll/g, String(ctx.cls || ''));
  out = out.replace(/%%/g, '**');
  if (out.indexOf('**') >= 0) out = out.split('**').join(String(ctx.keyword || ''));
  return out;
}
// 请求体归一（2026-12-06 修「每一集播出来都是同一个内容」）：
// 海阔里 `fetch(url, {method:'POST', body:{deviceId:'h5:…'}})`、
// `post(url, {page:1})` 这种「对象体」写法极常见，原生只收字符串，
// 老实现 `String(body)` 得到的是 "[object Object]"——接口一律 4xx，
// 规则 catch 里退回默认/兜底地址，于是不管点哪一集都播同一条。
// 这里按海阔口径序列化：对象体走 JSON，并补 Content-Type。
function __hkBodyOf(options, headers) {
  var body = options.body;
  if (body === undefined || body === null) return '';
  if (typeof body === 'string') return body;
  if (typeof body === 'object') {
    var hasCt = false;
    for (var k in headers) {
      if (Object.prototype.hasOwnProperty.call(headers, k) &&
          k.toLowerCase() === 'content-type') { hasCt = true; break; }
    }
    if (!hasCt && headers && typeof headers === 'object') {
      headers['Content-Type'] = 'application/json';
    }
    try { return JSON.stringify(body); } catch (e) { return String(body); }
  }
  return String(body);
}
// 子页取码查表（$.require 的 hiker://page/ 通道依赖；
// __HK_XPAGES 未注入时安全回落、MY_RULE 未定义时 typeof 守卫）。
function __hkPageParts(address) {
  var m = /^hiker:\/\/page\/([^?#]+)(?:\?([^#]*))?/.exec(String(address || ''));
  if (!m) return null;
  var path = m[1];
  try { path = decodeURIComponent(path); } catch (e) {}
  var ruleTitle = '';
  if (m[2]) {
    var pairs = m[2].split('&');
    for (var i = 0; i < pairs.length; i++) {
      var eq = pairs[i].indexOf('=');
      var k = eq >= 0 ? pairs[i].substring(0, eq) : pairs[i];
      if (k === 'rule') {
        ruleTitle = eq >= 0 ? pairs[i].substring(eq + 1) : '';
        try { ruleTitle = decodeURIComponent(ruleTitle); } catch (e) {}
      }
    }
  }
  return { path: path, rule: ruleTitle };
}
function __hkPageCodeOf(address) {
  var parts = __hkPageParts(address);
  if (!parts) return undefined;
  var ownTitle = '';
  try {
    if (typeof MY_RULE !== 'undefined' && MY_RULE) ownTitle = String(MY_RULE.title || '');
  } catch (e) {}
  var book = null;
  if (!parts.rule || parts.rule === ownTitle) {
    if (typeof __HK_PAGES === 'object' && __HK_PAGES) book = __HK_PAGES;
  } else if (typeof __HK_XPAGES === 'object' && __HK_XPAGES) {
    var hit = __HK_XPAGES[parts.rule];
    if (hit && typeof hit === 'object') book = hit;
  }
  if (!book) return undefined;
  if (book[parts.path] !== undefined) return String(book[parts.path]);
  var short = parts.path.split('/').pop();
  if (short && book[short] !== undefined) return String(book[short]);
  return undefined;
}
function __hkPageFetch(address) {
  var code = __hkPageCodeOf(address);
  if (code === undefined) {
    throw new Error('规则子页不存在或未随规则提供：' + String(address || ''));
  }
  return JSON.stringify({ rule: code });
}

function __hkRequest(url, options) {
  options = options || {};
  var target = typeof url === 'object' && url !== null ? String(url.url || '') : String(url || '');
  if (typeof url === 'object' && url !== null) {
    options = Object.assign({}, url, options);
    if (options.url) target = String(options.url);
  }
  // hiker://page/ 子页通道先行拦截（G1a/G1b）：在模板代入与
  // 原生请求之前，代入会改写查询串里的规则名、原生层也认不得
  // 这个协议。withHeaders 形态按 __hkRequest 既有口径包一层。
  // 他树 fetch/get/post/request 全经 __hkRequest，一处拦截
  // 即覆盖各入口（合并树另有裸 fetch 分支，此树没有，不另加）。
  if (target.indexOf('hiker://page/') === 0) {
    var pageBody = __hkPageFetch(target);
    if (options.withHeaders) {
      return JSON.stringify({ body: pageBody, headers: {} });
    }
    return pageBody;
  }
  target = __hkSubstituteFetchUrl(target);
  var __hkHeaders = __hkMergeHeaders(options.headers || {});
  var body = __HK_NATIVE.request({
    url: target,
    method: String(options.method || 'GET').toUpperCase(),
    headers: __hkHeaders,
    body: __hkBodyOf(options, __hkHeaders)
  });
  if (options.withHeaders) {
    // 原生请求层不回响应头：如实给空头表，只带正文（与 idj 运行时
    // 同一已知差异，规则按 body 取数不受影响）。
    return JSON.stringify({ body: body, headers: {} });
  }
  return body;
}
// 云盾标记守卫：原生 fetch 确认被 Cloudflare 挡住时，正文前加 \u0001CF
// 前缀回传（2026-12-06）。这里翻成中文错误抛出去，用户在站点页看到的是
// 「被盾挡住」而不是「暂无内容」——两者壳里能做的事完全不同。
function __hkGuardBlocked(out) {
  var text = typeof out === 'string' ? out : String(out == null ? '' : out);
  if (text.length > 2 && text.charCodeAt(0) === 1 && text.slice(1, 3) === 'CF') {
    throw new Error('这个站被 Cloudflare 盾挡住了（不是规则本身的问题），需要过盾中转才能取到内容');
  }
  return out;
}
fetch = function (url, options) {
  if (options && typeof options === 'object') return __hkGuardBlocked(__hkRequest(url, options));
  // 2026-12-06 修「鉴黄师这类站首页零条 / 播放页取不到」：无头
  // fetch(url) 原来直接走 __HK_NATIVE.fetch(url)，一个请求头都不带
  // —— 规则里写的 UA（__HK_UA）在这条路上丢了，站点按空 UA 或非浏览器
  // UA 直接回挑战页/403；而且原生那条 fetch 的过盾兜底只认无头请求，
  // 伪装通道在 Android 上又装不起来。统一改走 __hkRequest：合上规则 UA，
  // 走原生 requestJson 的「直连 → 过盾通道」完整升级链。
  return __hkGuardBlocked(__hkRequest(url, { headers: {} }));
};
fetchPC = fetch;
request = function (url, options) { return __hkGuardBlocked(__hkRequest(url, options || {})); };
get = function (url, headers) {
  return __hkGuardBlocked(__hkRequest(url, { method: 'GET', headers: headers || {} }));
};
post = function (url, body, options) {
  var headers = {};
  if (options && typeof options === 'object') {
    headers = options.headers || options;
  }
  return __hkGuardBlocked(__hkRequest(url, { method: 'POST', headers: headers, body: body }));
};

// ---------- 变量存储（会话级，信封回传 Dart 持久化） ----------
if (typeof __HK_VARS !== 'object' || __HK_VARS === null) var __HK_VARS = {};
getVar = function (key, fallback) {
  var k = String(key);
  if (Object.prototype.hasOwnProperty.call(__HK_VARS, k)) return __HK_VARS[k];
  return fallback === undefined ? '' : fallback;
};
// 变量落盘文本化（承接面补齐批，对他家 put 口径）：字符串原样、
// 其余 JSON 化——存对象再 JSON.parse(getMyVar(...)) 读回是他家
// 样例与存量规则的惯用法，此前 String(对象) 存成 "[object
// Object]" 必断。读侧不跟他家 getVar 的解析型回读（会打坏
// JSON.parse(getVar(...)) 惯用法），仍回原文（差异登记）。
function __hkVarText(value) {
  if (value === undefined || value === null) return '';
  if (typeof value === 'string') return value;
  try {
    var s = JSON.stringify(value);
    return s === undefined ? String(value) : s;
  } catch (e) { return String(value); }
}
putVar = function (key, value) {
  if (key !== null && typeof key === 'object') {
    if (typeof key.key === 'string') putVar(key.key, key.value);
    return;
  }
  __HK_VARS[String(key)] = __hkVarText(value);
};
// putVar2（他家同体近亲）：不吃对象形参的直写版。
putVar2 = function (key, value) {
  __HK_VARS[String(key)] = __hkVarText(value);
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

// ---------- 规则配置 config（G5） ----------
// 他家口径（LeeHikeView worker initConfig 源码）：config 是每
// 规则一份的持久对象，initConfig(value) 把 value 合并进既有
// config（非对象入参重置为 {}）；种子在宿主 privateVars 里跨
// 求值存活。此前原生路无此全局，886 条规则读 config.xxx 直接
// ReferenceError 整面崩。我方种子经 vars 仓 '__hk_config__'
// 键进出（组装尾写回、下一轮 prelude 自行解出），与 storage0
// 同通道；默认 {}。
var config = {};
try {
  var __hkCfgSeed = __HK_VARS['__hk_config__'];
  if (typeof __hkCfgSeed === 'string' && __hkCfgSeed) {
    var __hkCfgObj = JSON.parse(__hkCfgSeed);
    if (__hkCfgObj && typeof __hkCfgObj === 'object' &&
        !Array.isArray(__hkCfgObj)) config = __hkCfgObj;
  }
} catch (e) { config = {}; }
initConfig = function (value) {
  if (value && typeof value === 'object' && !Array.isArray(value)) {
    var merged = {};
    for (var k1 in config) {
      if (Object.prototype.hasOwnProperty.call(config, k1)) merged[k1] = config[k1];
    }
    for (var k2 in value) {
      if (Object.prototype.hasOwnProperty.call(value, k2)) merged[k2] = value[k2];
    }
    config = merged;
  } else {
    config = {};
  }
  try { __HK_VARS['__hk_config__'] = JSON.stringify(config); } catch (e) {}
  return config;
};

// ---------- 杂项 ----------
var __HK_TOASTS = [];
toast = function (text) { __HK_TOASTS.push(String(text == null ? '' : text)); };
copy = function () {};
// setError/error（官方 help_js）：规则主动报错——记进信封，壳在
// 「无条目产出」时把它当失败原因；返回值是入参本身（lazy 惯用法
// `return setError(...)` 靠它）。此前缺失，调用即 ReferenceError。
var __HK_ERROR = '';
setError = function (text) {
  __HK_ERROR = String(text == null ? '' : text);
  return text;
};
error = setError;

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

// evalPrivateJS（G4）：他家口径（worker 源码实证）不是泛型
// 私有求值——先用固定密钥 CryptoJS AES/ECB/PKCS7 解密
// （'hk6666666109' 右补 '0' 至 32 字节），再在模块作用域
// 求值解密产物。产物多为一整页页面脚本（js: 前缀、用
// setResult/MY_URL/fetch 等页面全局），我方组装形态是页
// 代码全局内联，全局 eval 的行为与之等价；他家的模块作用
// 域隔离（顶层 var 不漏全局）在我方不复刻，登记在案。解不
// 出（空明文）按他家抛错，让规则自己的 try/catch 或壳的
// 中文错误面承接，不静默回空。
evalPrivateJS = function (value) {
  var text = '';
  try {
    var key = CryptoJS.enc.Utf8.parse('hk6666666109'.padEnd(32, '0'));
    text = CryptoJS.AES.decrypt(String(value == null ? '' : value), key, {
      mode: CryptoJS.mode.ECB, padding: CryptoJS.pad.Pkcs7
    }).toString(CryptoJS.enc.Utf8);
  } catch (e) { text = ''; }
  if (!text) throw new Error('evalPrivateJS 解密失败');
  text = text.replace(/^\s*\.?js:/, '');
  return (0, eval)(text);
};

// parseLazyRule（G6，防御性补名）：真库复核订正——普查的
// 794 次计数全是 x5 页桥的同名方法（fy_bridge_app.parseLazyRule
// 等）与字符串字面量，裸全局调用实测 0 条；我方 x5 页桥面
// 在 WebView 路已有同名件。此全局件只防个别规则裸调硬崩，
// 语义取最小等价：函数入参以当前 input 直调；字符串入参
// 剥 @lazyRule=/js: 前缀后以当前 input 求值回结果。
parseLazyRule = function (lazy) {
  var currentInput = (typeof input !== 'undefined') ? input : '';
  if (typeof lazy === 'function') return lazy(currentInput);
  var code = String(lazy == null ? '' : lazy).trim();
  var at = code.indexOf('@lazyRule=');
  if (at >= 0) code = code.substring(at + '@lazyRule='.length);
  if (code.indexOf('.js:') === 0) code = code.substring(4);
  else if (code.indexOf('js:') === 0) code = code.substring(3);
  if (!code) return '';
  var savedInput = (typeof input !== 'undefined') ? input : undefined;
  try {
    input = currentInput;
    return (0, eval)(code);
  } finally {
    if (savedInput === undefined) { try { delete input; } catch (e) { input = undefined; } }
    else input = savedInput;
  }
};

// fetchCodeByWebView（G3，原生路降级）：WebView 路在隐藏
// WebView 里渲染后回 HTML；原生 QuickJS 同步桥内无法等待
// 一次 WebView 渲染往返，整条求值链改异步的改动面与本批
// 不匹配，故不路由 WebView 路——降级为带规则头的直连抓取
// （checkJs 等渲染类参数忽略），抓到回正文；抓不到/为空
// 时回空串（与 fetch 失败口径一致；我方原文的 setError 一
// 行已删——此垫片不另造全局报错，提示文案的缺失登记在案）。
fetchCodeByWebView = function (url, options) {
  var opt = options || {};
  var body = '';
  try {
    body = __hkRequest(String(url == null ? '' : url), {
      headers: opt.headers || {}
    });
  } catch (e) { body = ''; }
  if (typeof body !== 'string' || !body) {
    return '';
  }
  return body;
};

// startProxyServer（G7）：WebView 路把 code 登记在运行页、
// 由本地服务按 id 回放求值（MY_PARAMS＝请求参数、input
// 为空，返回值即响应正文/地址）。原生路同口径搬到信封：
// 这里只登记（id→code）并回 hiker://proxy/<id> 基址，
// 组装尾把登记表随信封带回 Dart（env.proxies）；规则拼的
// ?参数与 #.m3u8 尾巴原样留在地址上，点播解析命中
// hiker://proxy/ 时由客户端以 lazy 同路重放求值。
var __HK_PROXY_SERVERS = {};
var __hkProxySeq = 0;
startProxyServer = function (code) {
  var id = 'ps' + (++__hkProxySeq);
  __HK_PROXY_SERVERS[id] = String(code == null ? '' : code);
  return 'hiker://proxy/' + id;
};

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

// getResCode：取当前页（MY_URL）的源码，单次求值内缓存。
var __HK_RESCODE = null;
getResCode = function () {
  if (__HK_RESCODE === null) {
    try { __HK_RESCODE = String(fetch(MY_URL) || ''); }
    catch (e) { __HK_RESCODE = ''; }
  }
  return __HK_RESCODE;
};
// 同体别名（承接面补齐批，他家 globals 里成对出现、我方缺的）：
// getCode 与 getResCode 同体（他家两者同指 pageBody）；postRequest
// 与 post 同体。
getCode = getResCode;
postRequest = post;
// rc4 全局对象（官方 help_js 的 {encode, decode} 形态）：纯 JS
// 实现，encode 出十六进制、decode 入十六进制回原文（RFC 6229
// 向量在 harness 里验过）。
function __hkRc4Bytes(dataBytes, keyBytes) {
  var S = [];
  for (var i = 0; i < 256; i++) S.push(i);
  var j = 0;
  for (var i2 = 0; i2 < 256; i2++) {
    j = (j + S[i2] + keyBytes[i2 % keyBytes.length]) & 255;
    var t = S[i2]; S[i2] = S[j]; S[j] = t;
  }
  var out = [];
  var a = 0, b = 0;
  for (var n = 0; n < dataBytes.length; n++) {
    a = (a + 1) & 255;
    b = (b + S[a]) & 255;
    var t2 = S[a]; S[a] = S[b]; S[b] = t2;
    out.push(dataBytes[n] ^ S[(S[a] + S[b]) & 255]);
  }
  return out;
}
function __hkStrToBytes(text) {
  var un = unescape(encodeURIComponent(String(text == null ? '' : text)));
  var out = [];
  for (var i = 0; i < un.length; i++) out.push(un.charCodeAt(i) & 255);
  return out;
}
function __hkBytesToStr(bytes) {
  var bin = '';
  for (var i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
  try { return decodeURIComponent(escape(bin)); } catch (e) { return bin; }
}
rc4 = {
  encode: function (data, key) {
    return __hkBytesToHex(__hkRc4Bytes(
        __hkStrToBytes(data), __hkStrToBytes(key)));
  },
  decode: function (hex, key) {
    return __hkBytesToStr(__hkRc4Bytes(
        __hkHexToBytes(String(hex || '')), __hkStrToBytes(key)));
  }
};


// ---------- btoa / atob（WebView 自带，QuickJS 壳里没有） ----------
// CryptoJS 工厂的 Base64.stringify 走 btoa、Base64.parse 走 atob。
// 这两个的语义是「二进制字符串 ⇄ base64」：每个字符码就是一个字节，
// 超过 0xFF 的截断，跟上面按 UTF-8 编的 $.base64Encode 不是一回事，
// 所以不能复用那对帮手，只能按字节单独实现。缺了它们，规则里所有
// 走 CryptoJS.enc.Base64 的签名/令牌一步都算不出来（壳里表现成
// 「规则执行失败」），而 WebView 时代这是浏览器白送的全局。
if (typeof window.btoa !== 'function') {
  window.btoa = function (input) {
    var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    var s = String(input == null ? '' : input);
    var bytes = [];
    for (var i = 0; i < s.length; i++) bytes.push(s.charCodeAt(i) & 0xFF);
    var out = '';
    for (var j = 0; j < bytes.length; j += 3) {
      var b0 = bytes[j];
      var b1 = j + 1 < bytes.length ? bytes[j + 1] : 0;
      var b2 = j + 2 < bytes.length ? bytes[j + 2] : 0;
      out += chars.charAt(b0 >> 2);
      out += chars.charAt(((b0 & 3) << 4) | (b1 >> 4));
      out += j + 1 < bytes.length ? chars.charAt(((b1 & 15) << 2) | (b2 >> 6)) : '=';
      out += j + 2 < bytes.length ? chars.charAt(b2 & 63) : '=';
    }
    return out;
  };
}
if (typeof window.atob !== 'function') {
  window.atob = function (input) {
    var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    var clean = String(input == null ? '' : input).replace(/[^A-Za-z0-9+/=]/g, '');
    var out = '';
    for (var i = 0; i < clean.length; i += 4) {
      var e0 = chars.indexOf(clean.charAt(i));
      var e1 = chars.indexOf(clean.charAt(i + 1));
      var e2 = clean.charAt(i + 2) === '=' ? 0 : chars.indexOf(clean.charAt(i + 2));
      var e3 = clean.charAt(i + 3) === '=' ? 0 : chars.indexOf(clean.charAt(i + 3));
      if (e0 < 0 || e1 < 0) break;
      out += String.fromCharCode((e0 << 2) | (e1 >> 4));
      if (clean.charAt(i + 2) !== '=') out += String.fromCharCode(((e1 & 15) << 4) | (e2 >> 2));
      if (clean.charAt(i + 3) !== '=') out += String.fromCharCode(((e2 & 3) << 6) | e3);
    }
    return out;
  };
}

// ---------- $ 工具箱（常用子集） ----------
// select/input/b64（承接面补齐批，按他家 worker 源码 dollar 口径
// 补）：$(值, 提示, 标题, 选中序) 四参——select 的值是选项数组、
// input 的第二参是输入提示；两者都只把回调序列化进协议串
// （select://{options,title,selectedIndex,js}、
// input://{value,hint,js}），点按时由壳出对话框再回放回调（运行
// 页路已有对话框承接）。b64 是链上开关：开了之后 rule/lazyRule
// 的回调改走 eval(base64Decode("…")) 包装。
var $ = function (selector, headers, title, selectedIndex) {
  var base = typeof selector === 'string' ? selector : '';
  var b64Quote = null;
  var chain = Object.create($);
  function invoke(fn, rest) {
    return '(' + String(fn) + ')(' +
        rest.map(__hkSerializeArg).join(',') + ')';
  }
  chain.b64 = function (q) {
    b64Quote = b64Quote ? null : (q === "'" ? "'" : '"');
    return chain;
  };
  chain.rule = function (fn) {
    var rest = Array.prototype.slice.call(arguments, 1);
    var code = invoke(fn, rest);
    if (b64Quote) {
      code = 'eval(base64Decode(' + b64Quote + __hkB64Encode(code) +
          b64Quote + '))';
    }
    return base + '@rule=.js:' + code;
  };
  chain.lazyRule = function (fn) {
    var rest = Array.prototype.slice.call(arguments, 1);
    if (!b64Quote) return __hkRegisterLazy(fn, rest, base);
    var list = rest.slice();
    if (!list.length) list.push(base);
    else if (list[0] === undefined) list[0] = base;
    var code = '(' + String(fn) + ')(' +
        list.map(__hkSerializeArg).join(',') + ')';
    return base + '@lazyRule=.js:eval(base64Decode(' + b64Quote +
        __hkB64Encode(code) + b64Quote + '))';
  };
  chain.select = function (fn) {
    var rest = Array.prototype.slice.call(arguments, 1);
    return 'select://' + JSON.stringify({
      options: Array.isArray(selector) ? selector : [],
      title: title,
      selectedIndex: selectedIndex,
      js: invoke(fn, rest)
    });
  };
  chain.input = function (fn) {
    var rest = Array.prototype.slice.call(arguments, 1);
    return 'input://' + JSON.stringify({
      value: selector,
      hint: headers,
      js: invoke(fn, rest)
    });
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
// CommonJS 形承接（承接面补齐批）：他家 $.require 给模块代码注入
// $/module/exports/require 形参，module.exports= 与 $.exports= 两种
// 约定并存（exports 决议序与他家同：$.exports 被换优先，其次
// module.exports 被换或初始对象被填，最后回初始对象）。我方求值
// 必须留在全局作用域——pages 子页靠顶层 function 声明成全局
// （catalog 子页的 clip 就是这么被 find_rule 直调的），包函数作用
// 域会把声明关在里面——故只在求值期间把 module/exports 临时挂到
// 全局、事后原样恢复（含删除），嵌套 require 逐层存恢复。
// .json 地址按他家口径直接解 JSON 回对象、不走求值。
$.require = function (path, importParam) {
  var p = String(path || '');
  var local = null;
  // hiker://page/ 形态（G1）：本规则子页与 ?rule= 跨规则子页
  // 共用 fetch 的查表通道（__hkPageCodeOf）；查不到再落下面
  // 的全名/短名与远程口径。
  if (p.indexOf('hiker://page/') === 0) {
    var pageCode = __hkPageCodeOf(p);
    if (pageCode !== undefined) local = pageCode;
  }
  if (local === null && typeof __HK_PAGES === 'object' && __HK_PAGES) {
    if (__HK_PAGES[p] !== undefined) local = __HK_PAGES[p];
    else {
      var short = p.replace(/^hiker:\/\/page\//, '').replace(/^\//, '');
      if (__HK_PAGES[short] !== undefined) local = __HK_PAGES[short];
    }
  }
  var code;
  if (local !== null) code = String(local);
  else code = String(__HK_NATIVE.fetch(__hkSubstituteFetchUrl(p)) || '');
  code = code.replace(/^\s*\.?js:/, '');
  if (/\.json([?#]|$)/.test(p)) {
    try { return JSON.parse(code); } catch (e) {}
  }
  // 本地页模块缓存（对齐 LeeHikeView 的 moduleCache）：同一
  // 组装内重复 require 同一子页只求值一次、回同一 exports。
  // 只缓存本地页（hiker://page 与 __HK_PAGES 命中）；远程
  // require 保持每次真拉真跑的旧口径。
  if (local !== null &&
      Object.prototype.hasOwnProperty.call($.require.cache, p)) {
    return $.require.cache[p];
  }
  var prevExports = $.exports;
  var prevParam = $.importParam;
  var initial = {};
  var module = { exports: initial };
  $.exports = initial;
  $.importParam = importParam === undefined ? '' : importParam;
  var hadModule = 'module' in window;
  var prevModule = window.module;
  var hadExports = 'exports' in window;
  var prevGlobalExports = window.exports;
  window.module = module;
  window.exports = initial;
  var out = initial;
  try {
    // 求值作用域（适配批验收补，对齐 LeeHikeView 的模块语义）：
    // 被 require 的代码在函数作用域里跑（new Function 注入
    // module/exports 形参），顶层声明只活在模块内。此前用全
    // 局间接 eval：被 require 页的顶层函数声明会成全局词法
    // 绑定，模板生态的 `const { autoPage } = $.require(...)`
    // 解构写法随即撞名 SyntaxError（热播之家详情实测）。
    // 兼容旧惯例「require 后顶层声明当全局用」：跑完把模块
    // 顶层声明以赋值方式种到 window（赋值种名不建词法绑定、
    // 不挡后续 const 解构——已实测；且不覆盖宿主既有全局，
    // 只覆盖历次提升留下的名字）。
    var names = __hkDeclaredNames(code);
    var epilogue = '';
    if (names.length) {
      var parts = [];
      for (var ni = 0; ni < names.length; ni++) {
        var nm = names[ni];
        parts.push(JSON.stringify(nm) +
          ': (function () { try { return ' + nm +
          '; } catch (e) { return undefined; } })()');
      }
      epilogue = '\n;__hkPromote({ ' + parts.join(', ') + ' });';
    }
    var runner = new Function(
        'module', 'exports', '__hkPromote', code + epilogue);
    runner.call(window, module, initial, __hkPromoteDecls);
    if ($.exports !== initial) out = $.exports;
    else if (module.exports !== initial ||
        Object.keys(initial).length) out = module.exports;
  } finally {
    $.exports = prevExports;
    $.importParam = prevParam;
    if (hadModule) window.module = prevModule; else delete window.module;
    if (hadExports) window.exports = prevGlobalExports;
    else delete window.exports;
  }
  if (local !== null) $.require.cache[p] = out;
  return out;
};
$.require.cache = {};

// 扫被 require 代码的顶层声明名（function/var/let/const/
// class，行首形态）：只作「提升候选」，取不到值自动跳过。
function __hkDeclaredNames(code) {
  var names = [];
  var seen = {};
  var res = [
    /(?:^|[\n;])\s*function\s+([A-Za-z_$][\w$]*)\s*\(/g,
    /(?:^|[\n;])\s*(?:var|let|const)\s+([A-Za-z_$][\w$]*)/g,
    /(?:^|[\n;])\s*class\s+([A-Za-z_$][\w$]*)/g,
  ];
  for (var i = 0; i < res.length; i++) {
    var m;
    while ((m = res[i].exec(code)) !== null) {
      var n = m[1];
      if (seen[n]) continue;
      if (n === 'module' || n === 'exports' || n === '__hkPromote') {
        continue;
      }
      seen[n] = true;
      names.push(n);
      if (names.length >= 200) return names;
    }
  }
  return names;
}

// 把模块顶层声明以赋值种到 window：不覆盖宿主既有全局
// （只覆盖此前提升留下的同名），避免被 require 的页把
// fetch/log 等宿主面冲掉。
var __HK_PROMOTED = {};
function __hkPromoteDecls(obj) {
  for (var k in obj) {
    if (!Object.prototype.hasOwnProperty.call(obj, k)) continue;
    if (obj[k] === undefined) continue;
    if (window[k] !== undefined && !__HK_PROMOTED[k]) continue;
    try {
      window[k] = obj[k];
      __HK_PROMOTED[k] = true;
    } catch (e) {}
  }
}
// importRequire（他家同名件）：require 后把导出对象的成员摊到
// 全局（或指定 scope），原型链危险键跳过；非对象导出原样返回。
$.importRequire = function (path, importParam, scope) {
  var imported = $.require(path, importParam);
  if (!imported || typeof imported !== 'object' ||
      Array.isArray(imported)) {
    return imported;
  }
  var dest = scope || window;
  for (var k in imported) {
    if (!Object.prototype.hasOwnProperty.call(imported, k)) continue;
    if (k === '__proto__' || k === 'constructor' ||
        k === 'prototype') continue;
    dest[k] = imported[k];
  }
};
$.hiker = window;
// fetchCache(url, hours, options, version)／fc（适配批验收
// 补，G12）：带小时级缓存的 fetch——原版 API 清单里与
// requireCache 并列（他家 globals 表 fetchCache/fc 成对），
// 我方此前缺失（真规则「动物世界」首页死在 fc is not
// defined）。与 requireCache 的差别：只取正文不 eval、
// options 透传请求选项。缓存同走 vars 仓（跨求值存活、
// 组装尾整表写回）；version 参与缓存键（他家以版本号失效
// 旧缓存）。取不到回空串不硬崩，与 fetch 失败口径一致。
// 缓存键用垫片现成的 md5()（我方原文的 __hkMd5/__hkStrToBytes
// 形态已按接手审计改写，语义不变）。
fetchCache = function (url, hours, options, version) {
  var u = String(url || '');
  var ttl = (typeof hours === 'number' && hours > 0) ? hours * 3600000 : 0;
  var key = '__hk_fetchcache__' + md5(
      u + '|' + (version == null ? '' : String(version)) + '|' +
      (options ? JSON.stringify(options) : ''));
  if (ttl > 0) {
    try {
      var rawEntry = __HK_VARS[key];
      if (rawEntry) {
        var entry = JSON.parse(rawEntry);
        if (entry && typeof entry.text === 'string' &&
            (Date.now() - (entry.at || 0)) < ttl) return entry.text;
      }
    } catch (e) {}
  }
  var text = '';
  try {
    text = options ? String(__hkRequest(u, options) || '')
                   : String(fetch(u) || '');
  } catch (e) { text = ''; }
  if (text && ttl > 0) {
    try {
      __HK_VARS[key] = JSON.stringify({ at: Date.now(), text: text });
    } catch (e) {}
  }
  return text;
};
fc = fetchCache;

// getRandomColor()（适配批验收补，G12 同族）：随机颜色串，
// 规则拿它给标题/按钮文字上色（如 '<font color="' +
// getRandomColor() + '">…'）。原版有此全局，我方此前缺失
// （真规则「动物世界」首页死在 getRandomColor is not
// defined——fc 修好后暴露的下一处）。回 '#RRGGBB' 形态，
// 与 font color 的用法对位。
getRandomColor = function () {
  var hex = '0123456789ABCDEF';
  var c = '#';
  for (var i = 0; i < 6; i++) {
    c += hex.charAt(Math.floor(Math.random() * 16));
  }
  return c;
};

require = $.require;
requirejs = $.require;

// ---------- 本地文件族（原生路补齐，2026-12-06 文件批） ----------
// 官方 saveFile/getPath/readFile/deleteFile/fileExist：WebView 运行页
// 路早有（页内 map＋本地服务出文件），QuickJS 原生路此前整族缺失、
// 一调即 ReferenceError。鉴黄师 v17 的取流正死在这里：它把补好
// 分片令牌的清单 saveFile 本地化再 getPath 交播放器，原生路
// saveFile 抛错被它自己的 try/catch 吞成回落远程清单——远程清单
// 的分片行没补令牌，播放器拉不动（真机「详情全好、独播放死」，
// 同一规则在原版海阔可播）。原生路没有页内服务，改走信封：
// saveFile 的内容随求值信封回 Dart 落盘（与运行页同一个落点
// HaikuoSavedFiles），getPath 回 hiker://files/<名> 规范址、由
// 壳在取址判定里换成本地代理地址交给播放器；readFile 先查本次
// 求值的内存表，再查组装时注入的落盘快照 __HK_FILES_SEED
// （小文件带内容、大文件只有名字：fileExist 照样准、readFile
// 读不到大文件内容时回空，与运行页读不到时同口径）。
// 键空间（承接面补齐批改）：逐项对他家 worker 源码 filePath
// 规范化——带 hiker://files/ 前缀的剥前缀保留子路径、含 / 的无
// 前缀串判违规、无斜杠裸名补 data/ 前缀，键＝规范化后的相对
// 路径，不再 basename 扁平化。与已发布 WebView 路（页内扁平键）
// 就此分叉：两路各自自洽（同一路内 save/getPath/read 互指同
// 一份），跨路同名文件不再互通，差异登记在报告。
var __HK_FILES = {};
var __HK_FILE_NAMES = {};
var __HK_FILE_OPS = [];
(function () {
  var seed = (typeof __HK_FILES_SEED === 'object' && __HK_FILES_SEED) || {};
  for (var k in seed) { __HK_FILES[k] = String(seed[k]); __HK_FILE_NAMES[k] = 1; }
  var names = (typeof __HK_FILE_NAMES_SEED === 'object' && __HK_FILE_NAMES_SEED) || [];
  for (var i = 0; i < names.length; i++) __HK_FILE_NAMES[String(names[i])] = 1;
})();
// 路径规范化（他家 filePath 全逻辑）：违规回 null。违禁字符＝
// 反斜杠/冒号/?/#/% 与 Unicode 控制（Cc）、格式（Cf）字符；任一
// 段为空/./.. 违规；拼好的虚拟地址 ≤512 字节（UTF-8 计）。
// 违规语义逐项同他家：getPath/saveFile 抛错（规则可感知失败——
// v17 式 try/catch 规则在他家正是靠抛错走回落分支，静默吞会让
// 两边行为分叉）、readFile 回空串、deleteFile/fileExist 回
// false。saveFile 内容必须是字符串且不含 NUL 字节（他家同口径）。
// UTF-8 编码（__hkFilePath 的 512 字节校验用）。
function __hkUtf8Encode(s) {
  var out = [];
  s = String(s);
  for (var i = 0; i < s.length; i++) {
    var c = s.charCodeAt(i);
    if (c < 128) out.push(c);
    else if (c < 2048) out.push(192 | (c >> 6), 128 | (c & 63));
    else if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
      var cp = 0x10000 + ((c - 0xD800) << 10) + (s.charCodeAt(++i) - 0xDC00);
      out.push(240 | (cp >> 18), 128 | ((cp >> 12) & 63),
          128 | ((cp >> 6) & 63), 128 | (cp & 63));
    } else {
      out.push(224 | (c >> 12), 128 | ((c >> 6) & 63), 128 | (c & 63));
    }
  }
  return out;
}
function __hkWaFromBytes(bytes) {
  return CryptoJS.enc.Hex.parse(__hkBytesToHex(bytes));
}
function __hkFilePath(value) {
  if (typeof value !== 'string' || !value) return null;
  var path;
  if (value.indexOf('hiker://files/') === 0) {
    path = value.substring('hiker://files/'.length);
  } else if (value.indexOf('/') >= 0) {
    return null;
  } else {
    path = 'data/' + value;
  }
  if (!path || /[\\:?#%]/.test(path)) return null;
  if (/[\u0000-\u001F\u007F-\u009F\u00AD\u0600-\u0605\u061C\u06DD\u070F\u0890\u0891\u08E2\u180E\u200B-\u200F\u202A-\u202E\u2060-\u2064\u2066-\u206F\uFEFF\uFFF0-\uFFFB]/.test(path)) return null;
  // Cf 的星光面标签字符（U+E0001、U+E0020–U+E007F 的 UTF-16 形）。
  if (/\uDB40[\uDC01\uDC20-\uDC7F]/.test(path)) return null;
  var parts = path.split('/');
  for (var i = 0; i < parts.length; i++) {
    if (!parts[i] || parts[i] === '.' || parts[i] === '..') return null;
  }
  if (__hkUtf8Encode('hiker://files/' + path).length > 512) return null;
  return path;
}
function saveFile(name, content, flag) {
  var key = __hkFilePath(name);
  if (key === null) throw new Error('saveFile 路径不合法：' + String(name));
  if (typeof content !== 'string') {
    throw new Error('saveFile 内容必须是字符串');
  }
  if (content.indexOf('\0') >= 0) {
    throw new Error('saveFile 内容含 NUL 字节');
  }
  __HK_FILES[key] = content;
  __HK_FILE_NAMES[key] = 1;
  __HK_FILE_OPS.push({ op: 'save', name: key, content: content });
  return true;
}
function writeFile(name, content) { return saveFile(name, content, 0); }
function getPath(path) {
  var key = __hkFilePath(path);
  if (key === null) throw new Error('getPath 路径不合法：' + String(path));
  return 'hiker://files/' + key;
}
function readFile(name, flag) {
  var key = __hkFilePath(name);
  if (key === null) return '';
  return __HK_FILES[key] !== undefined ? __HK_FILES[key] : '';
}
function deleteFile(name) {
  var key = __hkFilePath(name);
  if (key === null) return false;
  var had = !!__HK_FILE_NAMES[key];
  if (!had) return false;
  delete __HK_FILES[key];
  delete __HK_FILE_NAMES[key];
  __HK_FILE_OPS.push({ op: 'delete', name: key });
  return true;
}
function fileExist(path) {
  var key = __hkFilePath(path);
  if (key === null) return false;
  return !!__HK_FILE_NAMES[key];
}
var fileExists = fileExist;
var exist = fileExist;
// fixM3u8/cacheM3u8/batchCacheM3u8：与运行页同实现口径（相对
// 地址按清单地址补全、落盘后回 getPath 址＋##原址）。fetch 带
// options 的形态走垫片 __hkRequest，失败回原址不拦播放。
function __hkHashString(s) {
  var h = 0;
  var text = String(s || '');
  for (var i = 0; i < text.length; i++) { h = (h * 31 + text.charCodeAt(i)) | 0; }
  return h;
}
function fixM3u8(url, content) {
  var base = String(url || '');
  var lines = String(content || '').split('\n');
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i];
    if (line.indexOf('#EXT-X-KEY') === 0 || line.indexOf('#EXT-X-MAP') === 0) {
      lines[i] = line.replace(/URI="([^"]+)"/, function (m, uri) {
        return 'URI="' + __hkResolveUrl(base, uri) + '"';
      });
    } else if (line && line.charAt(0) !== '#') {
      lines[i] = __hkResolveUrl(base, line.replace(/^\s+|\s+$/g, ''));
    }
  }
  return lines.join('\n');
}
function cacheM3u8(url, options, fileName) {
  var target = String(url || '');
  var opt = {};
  if (options && typeof options === 'object') opt = options;
  else if (typeof options === 'string' && !fileName) fileName = options;
  var content = '';
  try { content = fetch(target, opt); } catch (e) { content = ''; }
  if (!content) return target;
  content = fixM3u8(target, content);
  var name = fileName || ('cache_' + Math.abs(__hkHashString(target)) + '.m3u8');
  // 存取同址：带前缀存（键＝name 本身），与下面 getPath 同键——
  // 裸名存会落到 data/ 前缀键、与回址对不上（规范化后口径）。
  saveFile('hiker://files/' + name, content);
  return getPath('hiker://files/' + name) + '##' + target;
}
function batchCacheM3u8(urls, options) {
  var list = Array.isArray(urls) ? urls : [];
  var out = [];
  for (var i = 0; i < list.length; i++) {
    try { out.push(cacheM3u8(list[i], options)); }
    catch (e) { out.push(String(list[i])); }
  }
  return out;
}
var bcm = batchCacheM3u8;



// ---------- 宿主杂项（三期补面） ----------
// getParam：从 MY_URL 的查询串取参数（pages 小程序与详情代码常用）。
function getParam(key, fallback) {
  try {
    var url = String(typeof MY_URL !== 'undefined' ? MY_URL : '');
    var q = url.indexOf('?');
    if (q >= 0) {
      var pairs = url.substring(q + 1).split('&');
      for (var i = 0; i < pairs.length; i++) {
        var eq = pairs[i].indexOf('=');
        var k = eq >= 0 ? pairs[i].substring(0, eq) : pairs[i];
        if (decodeURIComponent(k) === String(key)) {
          return eq >= 0
              ? decodeURIComponent(pairs[i].substring(eq + 1))
              : '';
        }
      }
    }
  } catch (e) {}
  return fallback === undefined ? '' : fallback;
}
// setItem/getItem：规则级持久键值，走 vars 仓落盘（'__hk_item__' 前缀
// 与规则 putVar 的键空间隔开，避免互相踩）。
function setItem(key, value) {
  __HK_VARS['__hk_item__' + String(key)] = value == null ? '' : String(value);
}
function getItem(key, fallback) {
  var k = '__hk_item__' + String(key);
  if (Object.prototype.hasOwnProperty.call(__HK_VARS, k)) {
    return __HK_VARS[k];
  }
  return fallback === undefined ? '' : fallback;
}
function getIP() { return ''; }

// ---------- 选择器链声明式求值（三期） ----------
// 语义对位一期运行时的 evalDeclarative：`list;name&&chain...` 分段、
// 字段命名/位置映射、`.js:` 后处理；取值走原生 pdfa/pd 桥（CatVod
// 约定：pdfa 回元素外层 HTML 的 JSON 数组串，pd 按链尾取文本/属性）。
var __HK_HTML_TAGS = {
  a: 1, div: 1, span: 1, li: 1, ul: 1, ol: 1, img: 1, p: 1, h1: 1, h2: 1,
  h3: 1, h4: 1, h5: 1, h6: 1, body: 1, html: 1, section: 1, article: 1,
  dl: 1, dt: 1, dd: 1, table: 1, tr: 1, td: 1, th: 1, form: 1, input: 1,
  button: 1, i: 1, b: 1, em: 1, strong: 1, small: 1, figure: 1,
  figcaption: 1, header: 1, footer: 1, nav: 1, main: 1, video: 1,
  source: 1, script: 1, style: 1, title: 1, meta: 1, link: 1
};
function __hkChainTail(chain) {
  var parts = String(chain || '').split('&&')
      .map(function (x) { return x.trim(); })
      .filter(function (x) { return x !== ''; });
  if (parts.length > 1) {
    var last = parts[parts.length - 1];
    if (last === 'Text' || last === 'Html' || last === 'OuterHtml') {
      return last;
    }
    if (/^[A-Za-z_][\w:.-]*$/.test(last) && !__HK_HTML_TAGS[last.toLowerCase()]) {
      return last;
    }
  }
  return '';
}
function __hkNativePdfa(html, chain) {
  try {
    var raw = pdfa(html, chain);
    if (typeof raw === 'string') {
      var parsed = JSON.parse(raw || '[]');
      return parsed instanceof Array ? parsed : [];
    }
    return raw instanceof Array ? raw : [];
  } catch (e) { return []; }
}
function __hkNativePd(html, chain) {
  try {
    var v = pd(html, chain);
    return v == null ? '' : String(v);
  } catch (e) { return ''; }
}
function __hkResolveUrl(base, ref) {
  ref = String(ref || '').trim();
  if (!ref) return ref;
  if (/^[a-z][a-z0-9+.-]*:/i.test(ref) || ref.indexOf('//') === 0) return ref;
  var m = /^([a-z][a-z0-9+.-]*:\/\/[^/?#]+)([^?#]*)/i.exec(String(base || ''));
  if (!m) return ref;
  var origin = m[1];
  var path = m[2] || '/';
  if (ref.charAt(0) === '/') return origin + ref;
  if (ref.charAt(0) === '?' || ref.charAt(0) === '#') return origin + path + ref;
  var dir = path.substring(0, path.lastIndexOf('/') + 1);
  var segs = (dir + ref).split('/');
  var out = [];
  for (var i = 0; i < segs.length; i++) {
    if (segs[i] === '.') continue;
    if (segs[i] === '..') { out.pop(); continue; }
    out.push(segs[i]);
  }
  return origin + out.join('/');
}
// 返回字段对象数组；detailMode 时带 url 的条目补 text_2 集型，
// 让壳详情映射把它们认作选集（声明式详情链的标准形态就是集列表）。
// 字段名白名单与位置表与一期运行时 evalDeclarative 逐字对位
// （DECL_FIELD_NAMES / DECL_POSITIONAL）：段首在白名单里才算
// 命名字段并从链里摘掉，否则整段是选择器链、名按段序取。
var __HK_DECL_FIELDS = {
  title: 'title', pic: 'pic', pic_url: 'pic', img: 'pic',
  cover: 'pic', desc: 'desc', remarks: 'desc', note: 'desc',
  url: 'url', link: 'url', content: 'content',
  col_type: 'col_type', coltype: 'col_type'
};
var __HK_DECL_POSITIONAL = ['', 'title', 'pic', 'desc', 'url', 'content', 'col_type'];
// 搜索面位置表（官方 help_rules 搜索段序：列表;标题;链接;描述;
// 详情;图片）——与列表面不同，此前共用一张表导致搜索段序错位
// （文档对齐批补）。
var __HK_DECL_POSITIONAL_SEARCH = ['', 'title', 'url', 'desc', 'content', 'pic'];
// 单层求值：返回 {item, node} 对（node 是条目来源节点的 HTML，
// 供 ==> 嵌套的下一层在父节点内继续求值）。
function __hkEvalDeclLevel(html, text, opts) {
  var detailMode = !!(opts && opts.detailMode);
  var mode = (opts && opts.mode) || '';
  var inheritedUrl = (opts && opts.inheritedUrl) || '';
  var segments = String(text || '').split(';');
  var listChain = segments[0].trim();
  var nodes = (listChain === '' || listChain === '*')
    ? [html]
    : (__hkNativePdfa(html, listChain) || []);
  if (segments.length === 1) {
    // 只有一条链：整页取值算一个条目（一期运行时同语义）。
    var single = nodes.length ? __hkNativePd(html, listChain) : '';
    return single
      ? [{ item: { title: single, url: MY_URL, col_type: 'text_1' }, node: html }]
      : [];
  }
  var fields = [];
  for (var s = 1; s < segments.length; s++) {
    var seg = segments[s].trim();
    if (!seg) continue;
    var jsAt = seg.indexOf('.js:');
    var transform = '';
    var chainPart = seg;
    if (jsAt >= 0) {
      transform = seg.substring(jsAt + 4);
      chainPart = seg.substring(0, jsAt);
    }
    var segParts = chainPart.split('&&')
        .map(function (x) { return x.trim(); })
        .filter(function (x) { return x !== ''; });
    if (!segParts.length) continue;
    var name = '';
    if (segParts.length > 1) {
      var mapped = __HK_DECL_FIELDS[segParts[0].toLowerCase()];
      if (mapped) {
        name = mapped;
        segParts = segParts.slice(1);
      }
    }
    // 整段就是 '*'：官方口径是链接继承（取上级/当前页地址），
    // 不论它出现在第几段——不当普通字段链取值。
    if (seg === '*') name = 'url';
    if (!name) {
      name = (mode === 'search'
          ? __HK_DECL_POSITIONAL_SEARCH
          : __HK_DECL_POSITIONAL)[s] || '';
    }
    if (!name) continue;
    fields.push({ name: name, chain: segParts.join('&&'), js: transform, raw: seg });
  }
  var pairs = [];
  for (var n = 0; n < nodes.length; n++) {
    var node = String(nodes[n]);
    var item = {};
    var anyValue = false;
    for (var f = 0; f < fields.length; f++) {
      var field = fields[f];
      var value = __hkNativePd(node, field.chain);
      value = value == null ? '' : String(value);
      if (field.js) {
        try {
          value = String((0, eval)(
              '(function(input){ ' + field.js + ' })')(value) || '');
        } catch (e) { value = ''; }
      }
      if (value) anyValue = true;
      if (field.name === 'pic') {
        item.pic_url = __hkResolveUrl(MY_URL, value);
        item.pic = item.pic_url;
      } else if (field.name === 'url') {
        item.url = field.raw === '*'
            ? (inheritedUrl || MY_URL)
            : __hkResolveUrl(MY_URL, value);
      } else {
        item[field.name] = value;
      }
    }
    if (detailMode && item.url && !item.col_type) item.col_type = 'text_2';
    if (anyValue || item.title || item.url) pairs.push({ item: item, node: node });
  }
  return pairs;
}
// 声明式求值总入口：含 ==> 时逐层嵌套——每层在上一层条目的
// 节点内求值，子层 url 段为 '*' 时继承父条目地址（官方
// help_film_list_rules 的二级/嵌套写法；此前原生路完全缺失）。
function __hkEvalDeclarative(html, ruleText, detailMode, mode) {
  var text = String(ruleText || '').trim();
  if (!text || text === '*') return [];
  if (text.indexOf('==>') < 0) {
    return __hkEvalDeclLevel(html, text, {
      detailMode: detailMode, mode: mode, inheritedUrl: ''
    }).map(function (p) { return p.item; });
  }
  var levels = text.split('==>').map(function (x) { return x.trim(); })
      .filter(function (x) { return x !== ''; });
  if (!levels.length) return [];
  var pairs = __hkEvalDeclLevel(html, levels[0], {
    detailMode: false, mode: mode, inheritedUrl: ''
  });
  for (var li = 1; li < levels.length; li++) {
    var next = [];
    for (var pi = 0; pi < pairs.length; pi++) {
      var sub = __hkEvalDeclLevel(pairs[pi].node, levels[li], {
        detailMode: li === levels.length - 1 ? detailMode : false,
        mode: mode,
        inheritedUrl: pairs[pi].item.url || ''
      });
      for (var si = 0; si < sub.length; si++) next.push(sub[si]);
    }
    pairs = next;
  }
  return pairs.map(function (p) { return p.item; });
}
function __hkRunDeclarative(ruleText, mode) {
  var html = '';
  try { html = getResCode(); } catch (e) { html = ''; }
  setResult(__hkEvalDeclarative(html, ruleText, mode === 'detail', mode));
}

// ---------- link 型通用提取（三期） ----------
// link 型规则只有一个网址：m3u 播放列表按频道出卡，普通网页按带图
// 锚点出卡；详情在页内找媒体直链，找不到由壳客户端出中文降级说明。
function __hkRunLinkPage(url) {
  var text = '';
  try { text = String(fetch(url) || ''); } catch (e) { text = ''; }
  var items = [];
  if (/^\s*#EXTM3U/.test(text)) {
    var lines = text.split(/\r?\n/);
    var pending = '';
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].trim();
      if (line.indexOf('#EXTINF:') === 0) {
        var comma = line.lastIndexOf(',');
        pending = comma >= 0 ? line.substring(comma + 1).trim() : '';
      } else if (/^https?:\/\//i.test(line)) {
        items.push({
          title: pending || '频道', url: line, col_type: 'movie_1'
        });
        pending = '';
      }
    }
    setResult(items);
    return;
  }
  var anchors = __hkNativePdfa(text, 'a');
  var seen = {};
  for (var a = 0; a < anchors.length; a++) {
    var frag = String(anchors[a]);
    var hm = /href\s*=\s*"([^"]+)"/i.exec(frag) ||
        /href\s*=\s*'([^']+)'/i.exec(frag);
    if (!hm) continue;
    var href = hm[1].trim();
    if (!href || href.charAt(0) === '#' ||
        /^javascript:/i.test(href)) continue;
    var abs = __hkResolveUrl(url, href);
    if (seen[abs]) continue;
    seen[abs] = 1;
    var im = /<img[^>]*\ssrc\s*=\s*"([^"]+)"/i.exec(frag) ||
        /<img[^>]*\ssrc\s*=\s*'([^']+)'/i.exec(frag);
    var pic = im ? __hkResolveUrl(url, im[1]) : '';
    var title = frag.replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ').trim();
    if (!pic && !title) continue;
    items.push({
      title: title || '条目', pic: pic, url: abs, col_type: 'movie_3'
    });
  }
  setResult(items);
}
function __hkRunLinkDetail(url) {
  var text = '';
  try { text = String(fetch(url) || ''); } catch (e) { text = ''; }
  var found = [];
  var seen = {};
  var re = /https?:\/\/[^\s"'<>]+\.(?:m3u8|mp4)(?:\?[^\s"'<>]*)?/gi;
  var m;
  while ((m = re.exec(text)) !== null) {
    if (seen[m[0]]) continue;
    seen[m[0]] = 1;
    found.push({
      title: found.length ? '线路' + (found.length + 1) : '正片',
      url: m[0],
      col_type: 'text_2'
    });
  }
  setResult(found);
}
// 播放页取真地址（2026-12-06 增强，原口径只认 player_aaaa 与裸直链，
// 一批站因此「有分类有列表但点开播不了」）：
//   1. MacCMS 的 player_aaaa（encrypt 0 明文 / 1 地址编码 / 2 base64），
//      相对地址按播放页 URL 补全；
//   2. 内联播放器变量：url / file / source / video / videoUrl / m3u8 等
//      字段，值像媒体地址才收；
//   3. 页内媒体直链扫描（含 https:\/\/ 转义形态）；
//   4. 以上都没有时，进一层 iframe（播放页套播放页），在 iframe 页里
//      按 1—3 再找一次。
// 找到的地址回 setResult 一条，壳客户端再走一轮取址判定（直链/lazy/
// JSON 都认）。
function __hkPlayUrlFromHtml(html, base) {
  var text = String(html || '');
  if (!text) return '';
  var found = '';
  var at = text.indexOf('player_aaaa');
  if (at >= 0) {
    var open = text.indexOf('{', at);
    if (open >= 0) {
      var depth = 0;
      var end = -1;
      for (var i = open; i < text.length; i++) {
        var ch = text.charAt(i);
        if (ch === '{') depth++;
        else if (ch === '}') {
          depth--;
          if (depth === 0) { end = i; break; }
        }
      }
      if (end > open) {
        try {
          var cfg = JSON.parse(text.substring(open, end + 1));
          var u = String(cfg.url || '');
          if (u) {
            if (cfg.encrypt === 1 || cfg.encrypt === '1') {
              try { u = decodeURIComponent(u); } catch (e) {}
            } else if (cfg.encrypt === 2 || cfg.encrypt === '2') {
              u = __hkB64Decode(u);
            }
            found = __hkResolveUrl(base, u);
          }
        } catch (e) {}
      }
    }
  }
  if (!found) {
    var re = /["']?(?:url|file|src|source|video|videoUrl|video_url|m3u8|mp4|playUrl|play_url)["']?\s*[:=]\s*["']([^"']{8,})["']/gi;
    var mm;
    while ((mm = re.exec(text)) !== null) {
      var cand = String(mm[1] || '').trim();
      if (!cand) continue;
      if (/\.(?:m3u8|mp4|mkv|flv|ts)(?:\?|#|$)/i.test(cand) ||
          /\/(?:index\.m3u8|playlist\.m3u8|hls\/)/i.test(cand)) {
        found = __hkResolveUrl(base, cand);
        break;
      }
    }
  }
  if (!found) {
    var m = /https?:\/\/[^\s"'<>\\]+\.(?:m3u8|mp4)(?:\?[^\s"'<>\\]*)?/i.exec(text);
    if (m) found = m[0];
  }
  if (!found) {
    var esc = /https?:\\\/\\\/[^\s"'<>]+?\.(?:m3u8|mp4)[^\s"'<>]*/i.exec(text);
    if (esc) found = esc[0].split('\\/').join('/');
  }
  return found || '';
}
function __hkResolvePlayPage(url, headers) {
  var target = String(url || '');
  var opts;
  if (headers && typeof headers === 'object') opts = { headers: headers };
  var html = '';
  try {
    var raw = opts ? fetch(target, opts) : fetch(target);
    html = String(raw == null ? '' : raw);
  } catch (e) { html = ''; }
  var found = __hkPlayUrlFromHtml(html, target);
  if (!found) {
    var fm = /<iframe[^>]+src\s*=\s*["']([^"']+)["']/i.exec(html || '');
    if (fm) {
      var inner = __hkResolveUrl(target, fm[1]);
      if (inner && inner !== target) {
        var html2 = '';
        try {
          var raw2 = opts ? fetch(inner, opts) : fetch(inner);
          html2 = String(raw2 == null ? '' : raw2);
        } catch (e) { html2 = ''; }
        found = __hkPlayUrlFromHtml(html2, inner);
      }
    }
  }
  setResult(found ? [{ title: '正片', url: found, col_type: 'text_2' }] : []);
}

// ---------- Java 桥子集（三期） ----------
// 市面规则（含瓜子影视签名链）在 QuickJS 里调 java/javax 做
// AES/RSA/摘要：一期运行时有、二期垫片缺，三期按运行时同口径补：
// 字节数组用普通 JS 数组（有符号字节，与规则的 _jbytes/_pbytes
// 互转约定一致）；AES 走垫片已注入的 CryptoJS，RSA 用 BigInt
// DER 解析 + PKCS#1 v1.5（与一期运行时垫片同实现口径）。
function __hkJavaBytes(x) {
  if (x == null) return [];
  if (typeof x === 'string') return __hkUtf8Encode(x);
  var out = [];
  for (var i = 0; i < x.length; i++) out.push(x[i] & 255);
  return out;
}
function __hkJavaSigned(bytes) {
  var out = [];
  for (var i = 0; i < bytes.length; i++) {
    var b = bytes[i] & 255;
    out.push(b >= 128 ? b - 256 : b);
  }
  return out;
}
function __hkUtf8Encode(s) {
  var out = [];
  s = String(s);
  for (var i = 0; i < s.length; i++) {
    var c = s.charCodeAt(i);
    if (c < 128) out.push(c);
    else if (c < 2048) out.push(192 | (c >> 6), 128 | (c & 63));
    else if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
      var cp = 0x10000 + ((c - 0xD800) << 10) + (s.charCodeAt(++i) - 0xDC00);
      out.push(240 | (cp >> 18), 128 | ((cp >> 12) & 63),
          128 | ((cp >> 6) & 63), 128 | (cp & 63));
    } else {
      out.push(224 | (c >> 12), 128 | ((c >> 6) & 63), 128 | (c & 63));
    }
  }
  return out;
}
function __hkWaFromBytes(bytes) {
  return CryptoJS.enc.Hex.parse(__hkBytesToHex(bytes));
}
function __hkBytesFromWa(wa) {
  var out = [];
  var words = wa.words || [];
  var sig = wa.sigBytes || 0;
  for (var i = 0; i < sig; i++) {
    out.push((words[i >>> 2] >>> (24 - (i % 4) * 8)) & 255);
  }
  return out;
}
function JavaSecretKeySpec(bytes, algo) {
  this.keyBytes = __hkJavaBytes(bytes);
  this.algorithm = String(algo || 'AES');
}
function JavaIvParameterSpec(bytes) { this.ivBytes = __hkJavaBytes(bytes); }
function JavaMessageDigest(algo) {
  this.algo = String(algo || '').toUpperCase().replace(/-/g, '');
  this.buf = [];
}
JavaMessageDigest.getInstance = function (algo) {
  return new JavaMessageDigest(algo);
};
JavaMessageDigest.prototype.update = function (data) {
  var b = __hkJavaBytes(data);
  for (var i = 0; i < b.length; i++) this.buf.push(b[i]);
};
JavaMessageDigest.prototype.digest = function (data) {
  if (data !== undefined) this.update(data);
  var bytes;
  if (this.algo === 'MD5') bytes = __hkBytesFromWa(CryptoJS.MD5(__hkWaFromBytes(this.buf)));
  else if (this.algo === 'SHA1' || this.algo === 'SHA') bytes = __hkBytesFromWa(CryptoJS.SHA1(__hkWaFromBytes(this.buf)));
  else if (this.algo === 'SHA256') bytes = __hkBytesFromWa(CryptoJS.SHA256(__hkWaFromBytes(this.buf)));
  else if (this.algo === 'SHA512') bytes = __hkBytesFromWa(CryptoJS.SHA512(__hkWaFromBytes(this.buf)));
  else throw new Error('MessageDigest 不支持：' + this.algo);
  this.buf = [];
  return __hkJavaSigned(bytes);
};
JavaMessageDigest.prototype.reset = function () { this.buf = []; };
function __hkDerTlv(bytes, off) {
  var lenByte = bytes[off + 1];
  var len = 0;
  var head = 2;
  if (lenByte < 0x80) { len = lenByte; }
  else {
    var n = lenByte & 0x7f;
    head = 2 + n;
    for (var i = 0; i < n; i++) len = len * 256 + bytes[off + 2 + i];
  }
  return {
    tag: bytes[off], start: off + head, len: len,
    end: off + head + len, next: off + head + len
  };
}
function __hkDerKids(bytes, tlv) {
  var out = [];
  var pos = tlv.start;
  while (pos < tlv.end) { var c = __hkDerTlv(bytes, pos); out.push(c); pos = c.next; }
  return out;
}
function __hkDerInt(bytes, tlv) {
  var v = 0n;
  for (var i = tlv.start; i < tlv.end; i++) v = v * 256n + BigInt(bytes[i] & 255);
  return v;
}
function __hkBytesToBig(bytes) {
  var v = 0n;
  for (var i = 0; i < bytes.length; i++) v = v * 256n + BigInt(bytes[i] & 255);
  return v;
}
function __hkBigToBytes(v, k) {
  var out = new Array(k);
  for (var i = k - 1; i >= 0; i--) { out[i] = Number(v & 0xffn); v = v >> 8n; }
  return out;
}
function __hkModExp(base, exp, mod) {
  var result = 1n;
  var b = base % mod;
  var e = exp;
  while (e > 0n) {
    if (e & 1n) result = (result * b) % mod;
    e = e >> 1n;
    b = (b * b) % mod;
  }
  return result;
}
function __hkRsaKeyBytes(n) {
  var k = 0;
  var v = n;
  while (v > 0n) { k++; v = v >> 8n; }
  return k;
}
function JavaX509EncodedKeySpec(bytes) {
  this.encoded = __hkJavaBytes(bytes);
}
JavaX509EncodedKeySpec.prototype.getEncoded = function () {
  return __hkJavaSigned(this.encoded);
};
function JavaPKCS8EncodedKeySpec(bytes) {
  this.encoded = __hkJavaBytes(bytes);
}
JavaPKCS8EncodedKeySpec.prototype.getEncoded = function () {
  return __hkJavaSigned(this.encoded);
};
function JavaKeyFactory(algo) {
  if (String(algo || '').toUpperCase() !== 'RSA') {
    throw new Error('KeyFactory 不支持：' + algo);
  }
  this.algo = 'RSA';
}
JavaKeyFactory.getInstance = function (algo) { return new JavaKeyFactory(algo); };
JavaKeyFactory.prototype.generatePublic = function (spec) {
  var bytes = spec && spec.encoded ? spec.encoded : __hkJavaBytes(spec);
  var outer = __hkDerKids(bytes, __hkDerTlv(bytes, 0));
  var bitStr = outer[1];
  var seq = __hkDerKids(bytes, __hkDerTlv(bytes, bitStr.start + 1));
  var n = __hkDerInt(bytes, seq[0]);
  var e = __hkDerInt(bytes, seq[1]);
  return { __rsaKey: true, n: n, e: e, d: null, k: __hkRsaKeyBytes(n) };
};
JavaKeyFactory.prototype.generatePrivate = function (spec) {
  var bytes = spec && spec.encoded ? spec.encoded : __hkJavaBytes(spec);
  var outer = __hkDerKids(bytes, __hkDerTlv(bytes, 0));
  var oct = outer[2];
  var inner = bytes.slice(oct.start, oct.end);
  var seq = __hkDerKids(inner, __hkDerTlv(inner, 0));
  var n = __hkDerInt(inner, seq[1]);
  return {
    __rsaKey: true,
    n: n,
    e: __hkDerInt(inner, seq[2]),
    d: __hkDerInt(inner, seq[3]),
    k: __hkRsaKeyBytes(n)
  };
};
function __hkRsaDoFinal(cipher, data) {
  var key = cipher.keySpec;
  if (!key || !key.__rsaKey) throw new Error('RSA 密钥不对');
  var bytes = __hkJavaBytes(data);
  var k = key.k;
  if (cipher.mode === JavaCipher.ENCRYPT_MODE) {
    if (!key.e) throw new Error('RSA 公钥缺失');
    var psLen = k - bytes.length - 3;
    if (psLen < 8) throw new Error('RSA 数据太长');
    var em = [0, 2];
    for (var i = 0; i < psLen; i++) {
      var r = 0;
      while (r === 0) r = Math.floor(Math.random() * 256);
      em.push(r);
    }
    em.push(0);
    for (var j = 0; j < bytes.length; j++) em.push(bytes[j]);
    return __hkJavaSigned(__hkBigToBytes(__hkModExp(__hkBytesToBig(em), key.e, key.n), k));
  }
  var exp = key.d || key.e;
  if (!exp) throw new Error('RSA 私钥缺失');
  var m = __hkModExp(__hkBytesToBig(bytes), exp, key.n);
  var emBytes = __hkBigToBytes(m, k);
  var sep = -1;
  for (var s2 = 2; s2 < emBytes.length; s2++) {
    if (emBytes[s2] === 0) { sep = s2; break; }
  }
  if (emBytes[0] !== 0 || sep < 0) throw new Error('RSA 解密填充不对');
  return __hkJavaSigned(emBytes.slice(sep + 1));
}
function JavaCipher(transformation) {
  this.transformation = String(transformation || '');
  this.mode = 0;
  this.keySpec = null;
  this.ivSpec = null;
}
JavaCipher.getInstance = function (transformation) {
  return new JavaCipher(transformation);
};
JavaCipher.ENCRYPT_MODE = 1;
JavaCipher.DECRYPT_MODE = 2;
JavaCipher.prototype.init = function (mode, keySpec, ivSpec) {
  this.mode = mode;
  this.keySpec = keySpec;
  this.ivSpec = ivSpec || null;
};
JavaCipher.prototype.doFinal = function (data) {
  if (this.transformation.indexOf('RSA') === 0) {
    return __hkRsaDoFinal(this, data);
  }
  var t = this.transformation;
  var mode = CryptoJS.mode.CBC;
  if (/ECB/i.test(t)) mode = CryptoJS.mode.ECB;
  else if (/CTR/i.test(t)) mode = CryptoJS.mode.CTR;
  var padding = CryptoJS.pad.Pkcs7;
  if (/NoPadding/i.test(t)) padding = CryptoJS.pad.NoPadding;
  else if (/ZeroPadding/i.test(t)) padding = CryptoJS.pad.ZeroPadding;
  var cfg = { mode: mode, padding: padding };
  if (this.ivSpec) cfg.iv = __hkWaFromBytes(this.ivSpec.ivBytes);
  var keyWA = __hkWaFromBytes(this.keySpec ? this.keySpec.keyBytes : []);
  var bytes = __hkJavaBytes(data);
  var out;
  if (this.mode === JavaCipher.ENCRYPT_MODE) {
    out = CryptoJS.AES.encrypt(__hkWaFromBytes(bytes), keyWA, cfg).ciphertext;
  } else {
    out = CryptoJS.AES.decrypt(
        CryptoJS.lib.CipherParams.create({ ciphertext: __hkWaFromBytes(bytes) }),
        keyWA, cfg);
  }
  return __hkJavaSigned(__hkBytesFromWa(out));
};
var java = {
  security: {
    KeyFactory: JavaKeyFactory,
    MessageDigest: JavaMessageDigest,
    spec: {
      X509EncodedKeySpec: JavaX509EncodedKeySpec,
      PKCS8EncodedKeySpec: JavaPKCS8EncodedKeySpec
    }
  },
  lang: {
    Byte: { TYPE: 'byte' },
    Thread: {
      // sleep（承接面补齐批）：他家是虚拟 sleep——走挂起通道，
      // 每睡一段把当前列表快照成一帧做渐进渲染，本轮 lazy 禁用
      // （调用即抛错）。我方 QuickJS 同步求值没有 frames 机制，
      // 取最接近的无害实现：只校验参数（非负整数毫秒，与他家同
      // 口径抛错）、不真睡、不产帧。倒计时类规则靠 sleep＋
      // updateItem 组合，中间帧不渲染、最终态由 updateItem 落到
      // 结果行；lazy 内他家抛错而我方空转，方向更宽容（差异
      // 登记在报告）。
      sleep: function (milliseconds) {
        var n = Number(milliseconds);
        if (!isFinite(n) || Math.floor(n) !== n || n < 0) {
          throw new Error('Thread.sleep 参数须为非负整数毫秒');
        }
      }
    },
    reflect: {
      Array: {
        newInstance: function (type, n) {
          var a = new Array(n);
          for (var i = 0; i < n; i++) a[i] = 0;
          return a;
        }
      }
    }
  }
};
var javax = {
  crypto: {
    Cipher: JavaCipher,
    spec: {
      SecretKeySpec: JavaSecretKeySpec,
      IvParameterSpec: JavaIvParameterSpec
    }
  }
};
var Packages = { java: java, javax: javax };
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
  // 三期：规则自带 pages 子页（path → 代码），$.require 先查本地；
  // 筛选三件（地区/年份/排序）随分类请求回灌（全局 + 模板代入）。
  Map<String, String> pages = const {},
  // 适配批（G1b）：跨规则子页注入——目标规则标题 → 其 pages
  // （path → 代码）。规则以 fetch/$.require/requireCache 的
  // hiker://page/<path>?rule=<他规则名> 引用模板生态的共享
  // 页时，客户端按名查库组装到这里，prelude 的 __hkPageCodeOf
  // 与本规则 pages 共用一张查表口径。
  Map<String, Map<String, String>> xpages = const {},
  String area = '',
  String year = '',
  String sort = '',
  // 文档对齐批：页面类型与 hiker://page 参数（MY_TYPE/MY_PARAMS）。
  String type = '',
  Map<String, dynamic> params = const {},
  // 文件批：落盘文件的注入快照（saveFile 家族的跨求值读面）：
  // 小文件带内容进 __HK_FILES_SEED、大文件只有名字进
  // __HK_FILE_NAMES_SEED（fileExist 准、readFile 回空）。
  Map<String, String> savedFiles = const {},
  List<String> savedFileNames = const [],
  // 逆向 LeeHikeView 那套运行时里的 DOM 层（DOM.js + HTMLParser.js）：
  // 只有规则自己 new DOMParser() 时才由调用方传进来，没用到就是空串。
  String runtimeSource = '',
}) {
  final buffer = StringBuffer()
    ..writeln('var __HK_NATIVE = { setResult: setResult, fetch: fetch, '
        'request: request, pdfa: pdfa, pdfh: pdfh, pd: pd };')
    ..writeln('var __HK_VARS = ${jsonEncode(vars)};')
    ..writeln('var __HK_FILES_SEED = ${jsonEncode(savedFiles)};')
    ..writeln('var __HK_FILE_NAMES_SEED = ${jsonEncode(savedFileNames)};')
    ..writeln('var __HK_UA = ${jsonEncode(ua)};')
    ..writeln('var __HK_CTX = { cls: ${jsonEncode(cls)}, '
        'page: $page, keyword: ${jsonEncode(keyword)}, '
        'area: ${jsonEncode(area)}, year: ${jsonEncode(year)}, '
        'sort: ${jsonEncode(sort)} };')
    ..writeln('var __HK_PAGES = ${jsonEncode(pages)};')
    ..writeln('var __HK_XPAGES = ${jsonEncode(xpages)};');
  if (cryptoFactorySource.isNotEmpty) {
    buffer.writeln(cryptoFactorySource);
  }
  if (runtimeSource.isNotEmpty) {
    buffer.writeln(runtimeSource);
  }
  buffer
    ..writeln(haikuoJsPrelude)
    ..writeln('var MY_URL = ${jsonEncode(myUrl)};')
    ..writeln('var MY_PAGE = $page;')
    ..writeln('var MY_KEYWORD = ${jsonEncode(keyword)};')
    ..writeln('var MY_RULE = ${jsonEncode(rule)};')
    // 域内变量补齐（文档对齐批）：MY_HOME 由 MY_URL 取源、MY_TYPE
    // 是本次求值的页面类型、MY_PARAMS 是 hiker://page 参数（原生
    // 路暂无来源时给空对象，先免 ReferenceError）、MY_NAME 与
    // UA 常量与一期运行时同值。MY_NAME 取壳品牌名「鸿蒙视界」
    // （AndroidManifest android:label），不是合并树的 '魔蚁box'。
    ..writeln('var MY_HOME = (function () { '
        'var m = /^https?:\\/\\/[^/?#]+/.exec(MY_URL); '
        'return m ? m[0] : MY_URL; })();')
    ..writeln('var MY_TYPE = ${jsonEncode(type)};')
    ..writeln('var MY_PARAMS = ${jsonEncode(params)};')
    ..writeln("var MY_NAME = '鸿蒙视界';")
    ..writeln("var MOBILE_UA = 'Mozilla/5.0 (Linux; Android 13; Mobile) "
        "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36';")
    ..writeln("var PC_UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
        "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36';")
    ..writeln('var fyclass = ${jsonEncode(cls)};')
    ..writeln('var fyarea = ${jsonEncode(area)};')
    ..writeln('var fyyear = ${jsonEncode(year)};')
    ..writeln('var fysort = ${jsonEncode(sort)};')
    // 筛选地址四名（适配批 G2）：他家 addressFields 口径——
    // MY_CLASS_URL 等就是当前选中的 class/area/year/sort 值
    // 本身（模块 home() 里 cls = MY_CLASS_URL 后 abs(cls)
    // 拼址即此语义），与 fyclass 等同值、同一次注入，不另
    // 开第二通道；与 C123 的页码变量桥（从 lazy 字面量学名
    // 回灌）是不同机制、互不写同一变量。
    ..writeln('var MY_CLASS_URL = ${jsonEncode(cls)};')
    ..writeln('var MY_AREA_URL = ${jsonEncode(area)};')
    ..writeln('var MY_YEAR_URL = ${jsonEncode(year)};')
    ..writeln('var MY_SORT_URL = ${jsonEncode(sort)};');
  final pre = stripHaikuoJsPrefix(preRule);
  if (pre.isNotEmpty) buffer.writeln(pre);
  if (lazyCode.isNotEmpty) {
    buffer
      ..writeln('var input = ${jsonEncode(lazyInput)};')
      ..writeln('var __HK_LAZY_SET = false;')
      ..writeln('var __HK_LAZY_VALUE = undefined;')
      ..writeln('var __HK_INPUT0 = input;')
      ..writeln('try { __HK_LAZY_VALUE = (0, eval)(${jsonEncode(lazyCode)}); '
          '__HK_LAZY_SET = true; } catch (e) { '
          'throw new Error("lazy 解析失败：" + e); }')
      // 原版 lazy 归一：无返回值但 input 被改写时，新 input
      // 即地址（文件批按深挖报告第六节补齐）。
      ..writeln('if (__HK_LAZY_VALUE === undefined && '
          'input !== __HK_INPUT0) __HK_LAZY_VALUE = input;');
  } else {
    // 主代码包一层 try/catch：原版宿主里 setResult 是即时交付——
    // 规则先出条目、尾巴再抛错（典型：详情代码末尾调模板 autoPage
    // 匹配失败），产出不作废、异常只记账。我方此前整段裸跑：尾部
    // 一抛错整轮求值失败、已 setResult 的条目全丢。异常写进
    // __HK_ERROR 走信封 error 通道：客户端既有口径是「有产出就
    // 不抛、没产出才拿这句话当失败原因」，正好对接；规则已
    // setError 的不覆盖。
    buffer
      ..writeln('try {')
      ..writeln(stripHaikuoJsPrefix(mainScript))
      ..writeln('} catch (e) {'
          ' if (typeof __HK_ERROR === "undefined" || !__HK_ERROR)'
          ' __HK_ERROR = String(e && e.message || e); }');
  }
  buffer.writeln(r'''
;(function () {
  try { __HK_VARS['__hk_storage0__'] = JSON.stringify(storage0); } catch (e) {}
  // config 写回（G5）：规则可能整对象替换 config（不经
  // initConfig），收尾统一把当前值写进 vars 仓种子键。
  try {
    if (typeof config !== 'undefined' && config && typeof config === 'object')
      __HK_VARS['__hk_config__'] = JSON.stringify(config);
  } catch (e) {}
  var env = { __hkEnvelope: 1, vars: __HK_VARS };
  // startProxyServer 登记表（G7）：非空才随信封带回，客户
  // 端按 program 登记，点播命中 hiker://proxy/ 时重放。
  try {
    if (typeof __HK_PROXY_SERVERS !== 'undefined' &&
        __HK_PROXY_SERVERS && Object.keys(__HK_PROXY_SERVERS).length)
      env.proxies = __HK_PROXY_SERVERS;
  } catch (e) {}
  if (typeof __HK_RESULT_SET !== 'undefined' && __HK_RESULT_SET) env.items = __HK_RESULT;
  if (typeof __HK_LAZY_SET !== 'undefined' && __HK_LAZY_SET) env.lazy = __HK_LAZY_VALUE;
  if (typeof __HK_ERROR !== 'undefined' && __HK_ERROR) env.error = __HK_ERROR;
  if (typeof __HK_TOASTS !== 'undefined' && __HK_TOASTS && __HK_TOASTS.length) env.toasts = __HK_TOASTS;
  if (typeof __HK_FILE_OPS !== 'undefined' && __HK_FILE_OPS && __HK_FILE_OPS.length) env.files = __HK_FILE_OPS;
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
