import 'dart:convert';

import 'js_bridge.dart';

/// CatVod「路由型 js 接口」运行层。
///
/// 这类接口（如 2026-12-08 用户发的彩豆猫源）不导出任何函数，只给一个
/// `meta:{key,name,type}` 和一个 `api(app)`：`api` 被调用时往 app 上注册
/// 路由（`app.post('/homeVod', h)` 等），TVBox 那边再用 HTTP 逐路由请求。
/// 我们这边不起 HTTP，直接把 app 换成一个内存路由表，按需调 handler。
///
/// QuickJS 桥原生只给了 fetch / pdfa / pdfh / pd，没有 Node 的 Buffer、
/// require、window：下面这段垫片把能垫的垫上（Buffer 全套、URL、
/// TextDecoder、process、window/document 空壳、require 白名单），
/// 垫不出来的（node:crypto 的真加解密、cheerio 的 DOM 选择器）在调用时
/// 抛中文错误，由上层翻成「这个接口需要 Node 运行时」，绝不静默返回空。
const String _prelude = r'''
(function(){
  if (typeof globalThis === 'undefined') return;

  function domEmpty(){ return null; }
  if (typeof globalThis.window === 'undefined') {
    globalThis.window = globalThis;
    globalThis.self = globalThis;
  }
  if (typeof globalThis.document === 'undefined') {
    globalThis.document = {
      createElement: function(){ return { style:{}, appendChild: domEmpty, setAttribute: domEmpty, addEventListener: domEmpty }; },
      createElementNS: function(){ return { style:{}, appendChild: domEmpty, setAttribute: domEmpty }; },
      querySelector: domEmpty,
      querySelectorAll: function(){ return []; },
      getElementById: domEmpty,
      getElementsByTagName: function(){ return []; },
      addEventListener: domEmpty,
      body: { appendChild: domEmpty, style:{} },
      head: { appendChild: domEmpty },
      documentElement: { style:{} },
      cookie: ''
    };
  }
  if (typeof globalThis.navigator === 'undefined') {
    globalThis.navigator = { userAgent: 'okhttp/4.12', platform: 'android', language: 'zh-CN' };
  }
  if (typeof globalThis.location === 'undefined') {
    globalThis.location = { href: 'https://localhost/', protocol: 'https:', host: 'localhost', origin: 'https://localhost' };
  }
  if (typeof globalThis.localStorage === 'undefined') {
    var mem = {};
    globalThis.localStorage = {
      getItem: function(k){ return Object.prototype.hasOwnProperty.call(mem, k) ? mem[k] : null; },
      setItem: function(k, v){ mem[k] = String(v); },
      removeItem: function(k){ delete mem[k]; },
      clear: function(){ mem = {}; }
    };
  }
  if (typeof globalThis.process === 'undefined') {
    globalThis.process = {
      env: {}, argv: [], version: 'v18.0.0', platform: 'android',
      nextTick: function(fn){ try { fn(); } catch (e) {} },
      hrtime: function(){ return [Math.floor(Date.now()/1000), 0]; },
      exit: function(){},
      on: function(){}
    };
  }
  if (typeof globalThis.queueMicrotask === 'undefined') {
    globalThis.queueMicrotask = function(fn){ try { Promise.resolve().then(fn); } catch (e) {} };
  }
  if (typeof globalThis.TextEncoder === 'undefined') {
    globalThis.TextEncoder = function(){};
    globalThis.TextEncoder.prototype.encode = function(str){
      var out = [];
      var s = String(str);
      for (var i = 0; i < s.length; i++) {
        var c = s.charCodeAt(i);
        if (c < 0x80) out.push(c);
        else if (c < 0x800) out.push(0xC0 | (c >> 6), 0x80 | (c & 63));
        else if (c < 0xD800 || c >= 0xE000) out.push(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
        else { i++; var cc = 0x10000 + (((c & 0x3FF) << 10) | (s.charCodeAt(i) & 0x3FF));
          out.push(0xF0 | (cc >> 18), 0x80 | ((cc >> 12) & 63), 0x80 | ((cc >> 6) & 63), 0x80 | (cc & 63)); }
      }
      return out;
    };
  }
  if (typeof globalThis.TextDecoder === 'undefined') {
    globalThis.TextDecoder = function(){};
    globalThis.TextDecoder.prototype.decode = function(bytes){
      if (!bytes) return '';
      var arr = Array.prototype.slice.call(bytes);
      var s = '';
      for (var i = 0; i < arr.length;) {
        var b = arr[i++];
        if (b < 0x80) s += String.fromCharCode(b);
        else if (b < 0xE0) s += String.fromCharCode(((b & 31) << 6) | (arr[i++] & 63));
        else if (b < 0xF0) s += String.fromCharCode(((b & 15) << 12) | ((arr[i++] & 63) << 6) | (arr[i++] & 63));
        else { var cp = ((b & 7) << 18) | ((arr[i++] & 63) << 12) | ((arr[i++] & 63) << 6) | (arr[i++] & 63);
          cp -= 0x10000; s += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 1023)); }
      }
      return s;
    };
  }
  if (typeof globalThis.URL === 'undefined') {
    globalThis.URL = function(url, base){
      var full = String(url || '');
      if (base && !/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(full)) {
        full = String(base).replace(/\/+$/, '') + '/' + full.replace(/^\/+/, '');
      }
      var m = /^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/([^\/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/.exec(full) || [];
      this.href = full;
      this.protocol = m[1] || '';
      var hostpart = m[2] || '';
      var at = hostpart.lastIndexOf('@');
      this.username = at >= 0 ? hostpart.slice(0, at).split(':')[0] : '';
      this.password = at >= 0 ? (hostpart.slice(0, at).split(':')[1] || '') : '';
      var hostport = at >= 0 ? hostpart.slice(at + 1) : hostpart;
      this.host = hostport;
      this.hostname = hostport.split(':')[0];
      this.port = hostport.split(':')[1] || '';
      this.pathname = m[3] || '/';
      this.search = m[4] || '';
      this.hash = m[5] || '';
      this.searchParams = new URLSearchParamsShim(this.search);
      this.toString = function(){ return full; };
    };
    globalThis.URLSearchParams = globalThis.URLSearchParams || function(init){
      var self = this;
      self._map = {};
      if (typeof init === 'string') {
        String(init).replace(/^\?/, '').split('&').forEach(function(pair){
          if (!pair) return;
          var kv = pair.split('=');
          self._map[decodeURIComponent(kv[0])] = decodeURIComponent(kv[1] || '');
        });
      } else if (init && typeof init === 'object') {
        Object.keys(init).forEach(function(k){ self._map[k] = String(init[k]); });
      }
      self.get = function(k){ return self._map[k] === undefined ? null : self._map[k]; };
      self.set = function(k, v){ self._map[k] = String(v); };
      self.append = function(k, v){ self._map[k] = String(v); };
      self.has = function(k){ return self._map[k] !== undefined; };
      self.delete = function(k){ delete self._map[k]; };
      self.toString = function(){
        return Object.keys(self._map).map(function(k){
          return encodeURIComponent(k) + '=' + encodeURIComponent(self._map[k]);
        }).join('&');
      };
    };
  }
  function URLSearchParamsShim(query){
    var self = this;
    self._map = {};
    String(query || '').replace(/^\?/, '').split('&').forEach(function(pair){
      if (!pair) return;
      var kv = pair.split('=');
      self._map[decodeURIComponent(kv[0])] = decodeURIComponent(kv[1] || '');
    });
    self.get = function(k){ return self._map[k] === undefined ? null : self._map[k]; };
    self.set = function(k, v){ self._map[k] = String(v); };
    self.toString = function(){
      return Object.keys(self._map).map(function(k){
        return encodeURIComponent(k) + '=' + encodeURIComponent(self._map[k]);
      }).join('&');
    };
  }
  if (typeof globalThis.URLSearchParams === 'undefined') {
    globalThis.URLSearchParams = URLSearchParamsShim;
  }

  if (typeof globalThis.Buffer === 'undefined') {
    var B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    function b64encode(bytes, urlSafe){
      var out = '';
      for (var i = 0; i < bytes.length; i += 3) {
        var b0 = bytes[i], b1 = bytes[i+1], b2 = bytes[i+2];
        out += B64.charAt(b0 >> 2);
        out += B64.charAt(((b0 & 3) << 4) | ((b1 || 0) >> 4));
        out += b1 === undefined ? '=' : B64.charAt(((b1 & 15) << 2) | ((b2 || 0) >> 6));
        out += b2 === undefined ? '=' : B64.charAt(b2 & 63);
      }
      if (urlSafe) out = out.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
      return out;
    }
    function b64decode(str){
      var clean = String(str || '').replace(/[-_]/g, function(c){ return c === '-' ? '+' : '/'; }).replace(/[^A-Za-z0-9+\/=]/g, '');
      while (clean.length % 4 !== 0) clean += '=';
      var out = [];
      for (var i = 0; i < clean.length; i += 4) {
        var c0 = B64.indexOf(clean.charAt(i)), c1 = B64.indexOf(clean.charAt(i+1));
        var c2 = B64.indexOf(clean.charAt(i+2)), c3 = B64.indexOf(clean.charAt(i+3));
        out.push((c0 << 2) | (c1 >> 4));
        if (c2 !== -1 && clean.charAt(i+2) !== '=') out.push(((c1 & 15) << 4) | (c2 >> 2));
        if (c3 !== -1 && clean.charAt(i+3) !== '=') out.push(((c2 & 3) << 6) | c3);
      }
      return out;
    }
    function utf8Bytes(str){
      if (typeof TextEncoder !== 'undefined') return new TextEncoder().encode(str);
      return new TextEncoder().encode(String(str));
    }
    function toBytes(value, encoding){
      if (value && value.__isBuffer) return Array.prototype.slice.call(value.bytes);
      if (value instanceof ArrayBuffer) return Array.prototype.slice.call(new Uint8Array(value));
      if (Array.isArray(value)) return value.slice();
      if (value && value.byteLength !== undefined) return Array.prototype.slice.call(new Uint8Array(value));
      var text = String(value === undefined || value === null ? '' : value);
      if (encoding === 'base64' || encoding === 'base64url') return b64decode(text);
      if (encoding === 'hex') {
        var out = [];
        for (var i = 0; i + 1 < text.length; i += 2) out.push(parseInt(text.substr(i, 2), 16));
        return out;
      }
      return utf8Bytes(text);
    }
    function BufferShim(bytes){
      var arr = bytes || [];
      this.bytes = arr;
      this.length = arr.length;
      this.__isBuffer = true;
      this.toString = function(encoding){
        var enc = String(encoding || 'utf8').toLowerCase();
        if (enc === 'base64' || enc === 'base64url') return b64encode(arr, enc === 'base64url');
        if (enc === 'hex') return arr.map(function(b){ return ('0' + (b & 255).toString(16)).slice(-2); }).join('');
        var bins = arr.map(function(b){ return String.fromCharCode(b & 255); }).join('');
        try { return decodeURIComponent(escape(bins)); } catch (e) { return bins; }
      };
      this.toJSON = function(){ return { type: 'Buffer', data: arr }; };
      this.slice = function(a, b){ return new BufferShim(arr.slice(a, b)); };
      this.subarray = this.slice;
    }
    BufferShim.from = function(value, encoding){ return new BufferShim(toBytes(value, encoding)); };
    BufferShim.alloc = function(size, fill){
      var out = [];
      for (var i = 0; i < size; i++) out.push(typeof fill === 'number' ? fill : 0);
      return new BufferShim(out);
    };
    BufferShim.concat = function(list){
      var out = [];
      (list || []).forEach(function(buf){
        out = out.concat(toBytes(buf));
      });
      return new BufferShim(out);
    };
    BufferShim.isBuffer = function(value){ return !!(value && value.__isBuffer); };
    globalThis.Buffer = BufferShim;
  }

  if (typeof globalThis.require === 'undefined') {
    globalThis.require = function(name){
      var mod = String(name || '');
      if (mod === 'node:crypto' || mod === 'crypto') {
        return {
          createHash: function(){ throw new Error('这个接口用到 Node 的 crypto 模块，当前引擎跑不了'); },
          createDecipheriv: function(){ throw new Error('这个接口用到 AES 解密（node:crypto），当前引擎跑不了'); },
          createCipheriv: function(){ throw new Error('这个接口用到 AES 加密（node:crypto），当前引擎跑不了'); },
          randomBytes: function(n){
            var out = [];
            for (var i = 0; i < (n || 16); i++) out.push(Math.floor(Math.random() * 256));
            return Buffer.from(out);
          },
          randomUUID: function(){
            return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function(c){
              var r = Math.random() * 16 | 0;
              return (c === 'x' ? r : ((r & 3) | 8)).toString(16);
            });
          }
        };
      }
      if (mod === 'cheerio') {
        throw new Error('这个接口用到 cheerio 解析网页，当前引擎跑不了');
      }
      throw new Error('当前引擎没有 ' + mod + ' 这个模块');
    };
  }
})();
''';

/// 建 CatVod 路由调用的驱动脚本。
///
/// [siteKey] 为接口里的 `meta.key`（一个文件打多个站时用来挑）；
/// [route] 是 `app.post` 注册的路径；[body] 是请求体（TVBox 那边是 JSON）。
String buildCatVodDriverScript({
  required String script,
  required String siteKey,
  required String route,
  Map<String, dynamic> body = const {},
  bool withPrelude = true,
}) {
  final key = jsonEncode(siteKey);
  final path = jsonEncode(route);
  final payload = jsonEncode(body);
  return '''
${withPrelude ? _prelude : ''}
$script
;(async function(){
  function isSite(v){
    try {
      return !!v && typeof v === 'object' && v.meta && typeof v.api === 'function';
    } catch (e) { return false; }
  }
  function pick(key){
    var found = [];
    try { if (isSite(globalThis)) found.push(globalThis); } catch (e) {}
    var names = [];
    try { names = Object.getOwnPropertyNames(globalThis); } catch (e) { names = []; }
    for (var i = 0; i < names.length; i++) {
      var v;
      try { v = globalThis[names[i]]; } catch (e) { continue; }
      if (!isSite(v)) continue;
      var k = '';
      try { k = String(v.meta.key || ''); } catch (e) {}
      if (!key || k === key) found.push(v);
    }
    return found;
  }
  var site = pick($key)[0];
  if (!site) throw new Error('接口里找不到站点：' + $key);
  var routes = {};
  var app = {
    post: function(p, f){ routes[p] = f; return app; },
    get: function(p, f){ routes[p] = f; return app; },
    all: function(p, f){ routes[p] = f; return app; },
    use: function(){ return app; },
    redirect: function(){ return app; },
    config: {},
    site: (site.meta && site.meta.key) || ''
  };
  await site.api(app);
  var handler = routes[$path];
  if (typeof handler !== 'function') {
    var known = Object.keys(routes).join(',');
    throw new Error('接口没有注册 ' + $path + '（已注册：' + known + '）');
  }
  var req = {
    body: $payload,
    query: {},
    params: {},
    headers: {},
    method: 'POST',
    url: $path
  };
  var res = await handler(req);
  return res;
})();
''';
}

/// 调一次 CatVod 路由，返回解析后的 JSON（路径与经典 js 蜘蛛同一套解析）。
Future<Map<String, dynamic>> callCatVodRoute({
  required String script,
  required String siteKey,
  required String route,
  Map<String, dynamic> body = const {},
  int timeoutMs = 30000,
}) async {
  final driver = buildCatVodDriverScript(
    script: script,
    siteKey: siteKey,
    route: route,
    body: body,
  );
  final raw = await JsBridge.evalRaw(driver, timeoutMs: timeoutMs);
  return _asMap(raw);
}

Map<String, dynamic> _asMap(Object? raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) return Map<String, dynamic>.from(raw);
  if (raw is List) return {'list': raw};
  if (raw is String) {
    final text = raw.trim();
    if (text.isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(text);
    if (decoded is List) return {'list': decoded};
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  }
  return <String, dynamic>{};
}
