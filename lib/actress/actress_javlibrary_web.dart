import 'actress_adapter_http.dart' show ContentHttp;
import 'actress_models.dart' show avCodeKeysOverlap;
import 'javdb_api.dart' show javdbHtmlUnescape;

/// JavLibrary（javlibrary.com）按番号详情补全路
/// （2026-12-09 用户令，py jar 源区转交：本站纯资料库无
/// 播放链，落点是详情补全兜底一路）。
///
/// 取数通道现状（如实）：沙箱出口直连主站与镜像均超时零
/// 字节，且本站有 Cloudflare 类 JS 挑战先例（403/Just a
/// moment），HTTP 客户端解不了挑战。本路按公开版式写解析
/// （/cn/ 中文版详情页 video_* 区块 id），取数留 cookie
/// 注入点：手机侧浏览器过盾拿到 cf_clearance 后可带票直
/// 连；撞挑战页明确识别回空、不编造、不拖慢详情（调用方
/// 封顶超时）。真网命中率待真机验。
///
/// 搜索：vl_searchbyid.php?keyword=番号，精确命中时站方
/// 直接跳详情页，多个结果时回列表页（.video 卡片带番号
/// id 段），认亲口径与 JavDB/1wk 同：番号等价键交集才认。

typedef JavlibraryFetch = Future<String> Function(String url);

/// 镜像域名候选（主站优先，逐个试，任一出正文即用）。
const javlibraryBases = <String>[
  'https://www.javlibrary.com',
  'https://www.g7k.com',
];

class JavlibraryInfo {
  const JavlibraryInfo({
    this.code = '',
    this.title = '',
    this.cover = '',
    this.releaseDate = '',
    this.durationText = '',
    this.director = '',
    this.maker = '',
    this.label = '',
    this.series = '',
    this.score = '',
    this.cast = const <String>[],
    this.genres = const <String>[],
    this.stills = const <String>[],
  });

  final String code;
  final String title;
  final String cover;
  final String releaseDate;
  final String durationText;
  final String director;
  final String maker;
  final String label;
  final String series;
  final String score;
  final List<String> cast;
  final List<String> genres;

  /// 样本图（previewthumbs），与封面同图已剔。
  final List<String> stills;

  bool get isEmpty =>
      title.isEmpty &&
      cover.isEmpty &&
      releaseDate.isEmpty &&
      durationText.isEmpty &&
      director.isEmpty &&
      maker.isEmpty &&
      series.isEmpty &&
      score.isEmpty &&
      cast.isEmpty &&
      genres.isEmpty &&
      stills.isEmpty;
}

/// 挑战/拦截页识别：撞盾回 true，调用方回空不重试轰炸。
bool javlibraryChallengePage(String html) {
  final lower = html.toLowerCase();
  return lower.contains('just a moment') ||
      lower.contains('cf_chl') ||
      lower.contains('challenge-platform') ||
      lower.contains('attention required');
}

String _textOf(String html) => javdbHtmlUnescape(
  html.replaceAll(RegExp(r'<[^>]+>'), ' '),
).replaceAll(RegExp(r'\s+'), ' ').trim();

/// 取 id 区块内 .text 的文本（详情页 video_date 等同构）。
String _fieldText(String html, String id) {
  final block = RegExp(
    'id="$id"[^>]*>([\\s\\S]*?)(?=id="video_|</div>\\s*</div>)',
  ).firstMatch(html);
  if (block == null) return '';
  final body = block.group(1)!;
  final text = RegExp(
    r'class="text"[^>]*>([\s\S]*?)</(?:td|div|span)>',
  ).firstMatch(body);
  return _textOf(text?.group(1) ?? body);
}

/// 取 id 区块内全部链接文本（genres/cast/maker 等）。
List<String> _fieldLinks(String html, String id) {
  final block = RegExp(
    'id="$id"[^>]*>([\\s\\S]*?)(?=id="video_|</div>\\s*</div>)',
  ).firstMatch(html);
  if (block == null) return const [];
  final out = <String>[];
  for (final a in RegExp(
    r'<a[^>]*>([\s\S]*?)</a>',
  ).allMatches(block.group(1)!)) {
    final name = _textOf(a.group(1)!);
    if (name.isNotEmpty && !out.contains(name)) out.add(name);
  }
  return out;
}

/// 详情页解析（纯函数）。番号对不上（等价键无交集）回空
/// 信息，绝不拿别片数据冒充。
JavlibraryInfo javlibraryDetailOf(String html, {required String code}) {
  if (javlibraryChallengePage(html)) return const JavlibraryInfo();
  final pageCode = _fieldText(html, 'video_id');
  if (pageCode.isEmpty || !avCodeKeysOverlap(pageCode, code)) {
    return const JavlibraryInfo();
  }
  final titleMatch = RegExp(
    r'id="video_title"[^>]*>[\s\S]*?<a[^>]*>([\s\S]*?)</a>',
  ).firstMatch(html);
  var title = _textOf(titleMatch?.group(1) ?? '');
  // 标题常带番号前缀，剥掉只留片名。
  if (title.toUpperCase().startsWith(pageCode.toUpperCase())) {
    title = title.substring(pageCode.length).trim();
  }
  final jacket = RegExp(
    r'id="video_jacket_img"[^>]+src="([^"]+)"',
  ).firstMatch(html);
  var cover = javdbHtmlUnescape(jacket?.group(1)?.trim() ?? '');
  if (cover.startsWith('//')) cover = 'https:$cover';
  final length = _fieldText(html, 'video_length');
  final minutes = RegExp(r'(\d+)').firstMatch(length)?.group(1) ?? '';
  final review = _fieldText(html, 'video_review');
  final score = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(review)?.group(1) ?? '';
  final stills = <String>[];
  final thumbs = RegExp(
    r'class="previewthumbs"[^>]*>([\s\S]*?)</div>',
  ).firstMatch(html);
  if (thumbs != null) {
    for (final img in RegExp(
      r'<img[^>]+src="([^"]+)"',
    ).allMatches(thumbs.group(1)!)) {
      var url = javdbHtmlUnescape(img.group(1)!.trim());
      if (url.startsWith('//')) url = 'https:$url';
      if (!url.startsWith('http')) continue;
      if (url == cover) continue;
      if (!stills.contains(url)) stills.add(url);
      if (stills.length >= 24) break;
    }
  }
  return JavlibraryInfo(
    code: pageCode,
    title: title,
    cover: cover,
    releaseDate: _fieldText(html, 'video_date'),
    durationText: minutes.isEmpty ? '' : '$minutes 分钟',
    director: _fieldLinks(html, 'video_director').firstOrNull ?? '',
    maker: _fieldLinks(html, 'video_maker').firstOrNull ?? '',
    label: _fieldLinks(html, 'video_label').firstOrNull ?? '',
    series: _fieldLinks(html, 'video_series').firstOrNull ?? '',
    score: score,
    cast: _fieldLinks(html, 'video_cast'),
    genres: _fieldLinks(html, 'video_genres'),
    stills: stills,
  );
}

/// 搜索列表页认亲：.video 卡片 id 段带番号，等价才认，
/// 回详情相对路径（?v=... 形态），认不到回 null。
String? javlibraryDetailPathOf(String searchHtml, String code) {
  for (final card in RegExp(
    r'class="video"[^>]*>([\s\S]*?)(?=class="video"|</div>\s*</div>)',
  ).allMatches(searchHtml)) {
    final body = card.group(1)!;
    final idText = RegExp(
      r'class="id"[^>]*>([^<]+)<',
    ).firstMatch(body)?.group(1)?.trim();
    if (idText == null || !avCodeKeysOverlap(idText, code)) continue;
    final href = RegExp(r'href="([^"]*\?v=[^"]+)"').firstMatch(body);
    if (href != null) return javdbHtmlUnescape(href.group(1)!);
  }
  return null;
}

/// 按番号取补全信息全程：逐镜像试搜索，精确命中直达详情
/// 或列表认亲后拉详情。撞挑战/超时/认不到一律回空信息，
/// 不抛错（补全永远不挡开页，调用方再封顶超时）。
Future<JavlibraryInfo> javlibraryInfoForCode(
  JavlibraryFetch fetch,
  String code, {
  List<String> bases = javlibraryBases,
}) async {
  for (final base in bases) {
    try {
      final searchUrl =
          '$base/cn/vl_searchbyid.php?keyword=${Uri.encodeQueryComponent(code)}';
      final html = await fetch(searchUrl);
      if (javlibraryChallengePage(html)) continue;
      // 精确命中：搜索直接回详情页。
      final direct = javlibraryDetailOf(html, code: code);
      if (!direct.isEmpty) return direct;
      final path = javlibraryDetailPathOf(html, code);
      if (path == null) continue;
      final detailUrl = path.startsWith('http')
          ? path
          : '$base/cn/${path.replaceFirst(RegExp(r'^/'), '')}';
      final detailHtml = await fetch(detailUrl);
      if (javlibraryChallengePage(detailHtml)) continue;
      final info = javlibraryDetailOf(detailHtml, code: code);
      if (!info.isEmpty) return info;
    } catch (_) {
      // 本镜像落空试下一镜像。
    }
  }
  return const JavlibraryInfo();
}

/// 默认取数：桌面 UA 直连；[cookie] 为过盾票据注入点
/// （cf_clearance 等，手机侧浏览器过盾后带票）。
JavlibraryFetch javlibraryDefaultFetch({String cookie = ''}) {
  return (url) => ContentHttp()
      .get(
        url,
        headers: {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
              'AppleWebKit/537.36 (KHTML, like Gecko) '
              'Chrome/126.0 Safari/537.36',
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
          if (cookie.isNotEmpty) 'Cookie': cookie,
        },
      )
      .timeout(const Duration(seconds: 15));
}
