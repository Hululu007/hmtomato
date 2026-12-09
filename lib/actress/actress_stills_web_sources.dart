import 'actress_onewk_web.dart' show OnewkFetch, onewkDefaultFetch;
import 'javdb_api.dart' show javdbHtmlUnescape;

/// 剧照备用兜底源（2026-12-09 用户令）：站点→JavDB→1wk
/// 全空时，再按番号试 ltxlib → JavBus。单路取用不合并、
/// 拿不到回空由页面隐藏剧照区（定版不变）。
/// 沙箱出口不通，两站版式未真网核对：解析取保守口径——
/// 只收正文区图片、截断推荐区、排除站务图、剔封面同图、
/// 只剩一张视为封面回空。命中率待真机/真网验。

const ltxlibBaseUrl = 'https://ltxlib.dpdns.org';
const javbusBaseUrl = 'https://www.javbus.com';

List<String> _stillsOfHtml(String html, {String cover = ''}) {
  var text = html;
  for (final marker in const [
    '相关推荐',
    '相關推薦',
    '相关影片',
    '相關影片',
    '推荐影片',
    '推薦影片',
    'id="related"',
    "id='related'",
  ]) {
    final at = text.indexOf(marker);
    if (at > 0) text = text.substring(0, at);
  }
  final coverKey = cover.trim();
  final seen = <String>{};
  final stills = <String>[];
  void add(String raw) {
    final url = javdbHtmlUnescape(raw.trim());
    if (!url.startsWith('http://') && !url.startsWith('https://')) return;
    final lower = url.toLowerCase();
    if (lower.contains('logo') ||
        lower.contains('avatar') ||
        lower.contains('icon') ||
        lower.contains('banner') ||
        lower.contains('emoji') ||
        lower.contains('sprite') ||
        lower.contains('loading')) {
      return;
    }
    if (coverKey.isNotEmpty && url == coverKey) return;
    if (seen.add(url) && stills.length < 24) stills.add(url);
  }

  // JavBus 样图区：#sample-waterfall 内 a.sample-box href 是大图。
  final sampleAt = text.indexOf('sample-waterfall');
  if (sampleAt >= 0) {
    final section = text.substring(sampleAt);
    for (final m in RegExp(
      r'''<a[^>]+href\s*=\s*["']([^"']+)["']''',
      caseSensitive: false,
    ).allMatches(section)) {
      add(m.group(1)!);
    }
    if (stills.length >= 2) return stills;
    stills.clear();
    seen.clear();
  }
  for (final m in RegExp(
    r'''<img[^>]+(?:src|data-src|data-original)\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  ).allMatches(text)) {
    add(m.group(1)!);
  }
  if (stills.length < 2) return const [];
  return stills;
}

/// ltxlib 详情页剧照解析（纯函数）。
List<String> ltxlibStillsOf(String html, {String cover = ''}) =>
    _stillsOfHtml(html, cover: cover);

/// JavBus 详情页剧照解析（纯函数，样图区优先）。
List<String> javbusStillsOf(String html, {String cover = ''}) =>
    _stillsOfHtml(html, cover: cover);

Future<List<String>> ltxlibStillsForCode(
  OnewkFetch fetch,
  String code, {
  String cover = '',
}) async {
  final html = await fetch(
    '$ltxlibBaseUrl/movie/${Uri.encodeComponent(code.trim().toUpperCase())}',
  );
  return ltxlibStillsOf(html, cover: cover);
}

Future<List<String>> javbusStillsForCode(
  OnewkFetch fetch,
  String code, {
  String cover = '',
}) async {
  final html = await fetch(
    '$javbusBaseUrl/${Uri.encodeComponent(code.trim().toUpperCase())}',
  );
  return javbusStillsOf(html, cover: cover);
}

/// 默认取数与 1wk 同套桌面 UA。
Future<String> stillsWebDefaultFetch(String url) => onewkDefaultFetch(url);
