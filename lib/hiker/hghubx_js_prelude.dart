import 'dart:convert';

/// HGhubX 宿主垫片与驱动组装（海阔三期：HGhubX 真运行）。
///
/// HGhubX 规则（顶层 `{manifest, code}`）的宿主契约与经典海阔
/// 完全不同：code 是一整段 JS，入口是 `module.exports = {…}`
/// 的方法集（init/home/tags/category/search/detail/playback…，
/// 方法收一个 input 对象、同步返回结构化对象），网络/存储/
/// 账号全走 `host.*`：
/// - `host.fetch({url, method, headers, body, timeoutMs})`
///   同步、回 `{status, text}`；
/// - `host.storage.get/set` 同步字符串 KV；
/// - `host.auth.token` 宿主登录令牌；
/// - `host.crypto.*` 加密件（账号加密通道用）。
///
/// 壳的 QuickJS 桥原生 `request` 只回正文、不回状态码与响应头
/// （与 idj 运行时同一已知差异）：垫片把非空正文合成
/// `{status: 200, text}`，空正文/失败按网络错误抛（规则自身的
/// api 封装会据此换线重试，语义对得上）。timeoutMs 原生层没有
/// 对应参数，忽略（桥有整体超时兜底）。
///
/// 账号加密通道（ECDH P-256＋AES-256-GCM）壳内没有实现：
/// host.crypto 的 ecdh/gcm 四件如实抛 E_UNSUPPORTED，驱动翻
/// 成 errorCode=UNSUPPORTED，客户端给中文说明——只影响
/// login/register 等账号面，五面（home/tags/category/search/
/// detail/playback）走明文 api 通道、不经加密件（黄果短剧
/// v1.2.1 样本实证：五面方法只用 host.fetch/storage/auth）。
/// base64 两件是纯编解码、给真实现（账号通道的 nonce/正文
/// 编码在用，形状按样本调用点对位：encode 回 `{b64}`、
/// decode 回 `{text}`）。

/// HGhubX 宿主垫片（JS）：在原生全局之上装 `host` 与 `module`。
///
/// 全部用赋值不用函数声明：原生全局（request/setResult）必须
/// 先被驱动存进 `__HG_NATIVE`，函数声明会提升、抢在存档之前
/// 覆盖原生引用（与二期垫片同一纪律）。
const String hghubxJsPrelude = r'''
// ---------- 字节编解码（base64，UTF-8/二进制串双形态） ----------
var __hgB64Chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
function __hgBytesOf(value) {
  var s = String(value == null ? '' : value);
  var out = [];
  for (var i = 0; i < s.length; i++) {
    var c = s.charCodeAt(i);
    if (c < 0x80) out.push(c);
    else if (c < 0x800) out.push(0xC0 | (c >> 6), 0x80 | (c & 63));
    else if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
      var c2 = s.charCodeAt(++i);
      var cp = 0x10000 + ((c - 0xD800) << 10) + (c2 - 0xDC00);
      out.push(0xF0 | (cp >> 18), 0x80 | ((cp >> 12) & 63), 0x80 | ((cp >> 6) & 63), 0x80 | (cp & 63));
    } else out.push(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
  }
  return out;
}
function __hgB64EncodeBytes(bytes) {
  var out = '';
  for (var i = 0; i < bytes.length; i += 3) {
    var b0 = bytes[i], b1 = i + 1 < bytes.length ? bytes[i + 1] : 0, b2 = i + 2 < bytes.length ? bytes[i + 2] : 0;
    out += __hgB64Chars.charAt(b0 >> 2);
    out += __hgB64Chars.charAt(((b0 & 3) << 4) | (b1 >> 4));
    out += i + 1 < bytes.length ? __hgB64Chars.charAt(((b1 & 15) << 2) | (b2 >> 6)) : '=';
    out += i + 2 < bytes.length ? __hgB64Chars.charAt(b2 & 63) : '=';
  }
  return out;
}
function __hgB64DecodeToBytes(text) {
  var clean = String(text == null ? '' : text).replace(/[^A-Za-z0-9+/=]/g, '');
  var bytes = [];
  for (var i = 0; i + 3 < clean.length + 1 && i < clean.length; i += 4) {
    var e0 = __hgB64Chars.indexOf(clean.charAt(i)), e1 = __hgB64Chars.indexOf(clean.charAt(i + 1));
    var e2 = clean.charAt(i + 2) === '=' ? 0 : __hgB64Chars.indexOf(clean.charAt(i + 2));
    var e3 = clean.charAt(i + 3) === '=' ? 0 : __hgB64Chars.indexOf(clean.charAt(i + 3));
    if (e0 < 0 || e1 < 0) break;
    bytes.push((e0 << 2) | (e1 >> 4));
    if (clean.charAt(i + 2) !== '=') bytes.push(((e1 & 15) << 4) | (e2 >> 2));
    if (clean.charAt(i + 3) !== '=') bytes.push(((e2 & 3) << 6) | e3);
  }
  return bytes;
}
function __hgUtf8OfBytes(bytes) {
  var out = '';
  for (var j = 0; j < bytes.length; j++) {
    var b = bytes[j];
    if (b < 0x80) out += String.fromCharCode(b);
    else if (b >= 0xC0 && b < 0xE0 && j + 1 < bytes.length) { out += String.fromCharCode(((b & 31) << 6) | (bytes[j + 1] & 63)); j++; }
    else if (b >= 0xE0 && b < 0xF0 && j + 2 < bytes.length) { out += String.fromCharCode(((b & 15) << 12) | ((bytes[j + 1] & 63) << 6) | (bytes[j + 2] & 63)); j += 2; }
    else if (b >= 0xF0 && j + 3 < bytes.length) {
      var cp = ((b & 7) << 18) | ((bytes[j + 1] & 63) << 12) | ((bytes[j + 2] & 63) << 6) | (bytes[j + 3] & 63);
      cp -= 0x10000;
      out += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF));
      j += 3;
    }
  }
  return out;
}

// ---------- host 宿主 ----------
var host = {
  fetch: function (opts) {
    opts = opts || {};
    var url = String(opts.url || '');
    var method = String(opts.method || 'GET').toUpperCase();
    var headers = {};
    if (opts.headers && typeof opts.headers === 'object') {
      for (var k in opts.headers) {
        if (Object.prototype.hasOwnProperty.call(opts.headers, k)) headers[k] = String(opts.headers[k]);
      }
    }
    var body = '';
    if (opts.body !== undefined && opts.body !== null) {
      body = typeof opts.body === 'string' ? opts.body : JSON.stringify(opts.body);
    }
    var raw = __HG_NATIVE.request({ url: url, method: method, headers: headers, body: body });
    if (raw === null || raw === undefined || raw === '') {
      // 原生请求层失败与空正文不分（已知差异）：按网络错误抛，
      // 规则自己的重试/换线逻辑会接住。
      throw new Error('网络请求失败');
    }
    return { status: 200, text: String(raw), headers: {} };
  },
  storage: {
    get: function (key) {
      var k = String(key);
      return Object.prototype.hasOwnProperty.call(__HG_STORAGE, k) ? __HG_STORAGE[k] : null;
    },
    set: function (key, value) {
      __HG_STORAGE[String(key)] = value == null ? '' : String(value);
    },
    remove: function (key) { delete __HG_STORAGE[String(key)]; }
  },
  auth: { token: (typeof __HG_AUTH_TOKEN === 'string' ? __HG_AUTH_TOKEN : '') },
  crypto: {
    base64Encode: function (value) {
      var bytes;
      if (value && typeof value === 'object' && typeof value.b64 === 'string') return { b64: value.b64 };
      bytes = __hgBytesOf(value);
      return { b64: __hgB64EncodeBytes(bytes) };
    },
    base64Decode: function (value) {
      var b64 = '';
      if (typeof value === 'string') b64 = value;
      else if (value && typeof value === 'object' && typeof value.b64 === 'string') b64 = value.b64;
      var bytes = __hgB64DecodeToBytes(b64);
      return { text: __hgUtf8OfBytes(bytes), b64: b64 };
    },
    ecdhP256Create: function () { throw new Error('E_UNSUPPORTED: ecdhP256Create'); },
    ecdhP256Derive: function () { throw new Error('E_UNSUPPORTED: ecdhP256Derive'); },
    aes256GcmEncrypt: function () { throw new Error('E_UNSUPPORTED: aes256GcmEncrypt'); },
    aes256GcmDecrypt: function () { throw new Error('E_UNSUPPORTED: aes256GcmDecrypt'); }
  }
};

// ---------- CommonJS 入口（规则 code 给 module.exports 赋值） ----------
var module = { exports: {} };
var exports = module.exports;
''';

/// 组装一次 HGhubX 方法调用的完整脚本：存原生引用 → 存储注入
/// → 宿主垫片 → 规则 code → 驱动（按方法名＋input 对象调用
/// module.exports 的方法，结果与存储经信封回传）。
///
/// 信封：`{__hgEnvelope:1, ok, errorCode, error, result, storage}`；
/// errorCode ∈ NO_METHOD（规则没这个方法）/ UNSUPPORTED（账号
/// 加密通道未提供）/ RULE_ERROR（其余，error 只进日志）。
String buildHghubxEvalScript({
  required String code,
  required Map<String, String> storage,
  required String op,
  required Map<String, dynamic> input,
  String authToken = '',
}) {
  final buffer = StringBuffer()
    ..writeln('var __HG_NATIVE = { request: request, setResult: setResult };')
    ..writeln('var __HG_STORAGE = ${jsonEncode(storage)};')
    ..writeln('var __HG_AUTH_TOKEN = ${jsonEncode(authToken)};')
    ..writeln(hghubxJsPrelude)
    ..writeln(code)
    ..writeln('''
;(function () {
  var env = { __hgEnvelope: 1, ok: false, errorCode: '', error: '', result: null };
  try {
    var ex = (typeof module !== 'undefined' && module && module.exports) || {};
    var fn = ex[${jsonEncode(op)}];
    if (typeof fn !== 'function') {
      env.errorCode = 'NO_METHOD';
      env.error = '规则没有实现该方法';
    } else {
      var r = fn(${jsonEncode(input)});
      env.ok = true;
      env.result = r === undefined ? null : r;
    }
  } catch (e) {
    var msg = String((e && e.message) || e);
    env.errorCode = msg.indexOf('E_UNSUPPORTED') >= 0 ? 'UNSUPPORTED' : 'RULE_ERROR';
    env.error = msg;
  }
  env.storage = __HG_STORAGE;
  __HG_NATIVE.setResult(env);
})();''');
  return buffer.toString();
}
