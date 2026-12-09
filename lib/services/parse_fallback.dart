import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// 解析兜底链（学油猴 VIP 解析脚本的源轮换逻辑，代码自写、不注入）：
/// 解析源是用户自加的接口模板（`https://<解析站>/?url={url}` 形态，
/// `{url}` 占位填编码后的原播放页地址；无占位则直接拼在末尾）。
/// 不内置任何解析源。蜘蛛取流回 parse=1/空址时按健康度排序逐源
/// 请求、响应里嗅探 m3u8/mp4 直链，拿到即播；单源超时封顶，
/// 全失败回原错误。健康度记成功/失败次数，活源自动提前。

const String kParseFallbackSourcesKey = 'parse_fallback_sources_v1';

/// 单源请求超时封顶。
const Duration kParseFallbackTimeout = Duration(seconds: 8);

class ParseSource {
  const ParseSource({
    required this.name,
    required this.template,
    this.success = 0,
    this.fail = 0,
  });

  final String name;

  /// 接口模板，含 `{url}` 占位或以 `url=` 结尾待拼接。
  final String template;
  final int success;
  final int fail;

  int get health => success - fail;

  ParseSource copyWith({int? success, int? fail}) => ParseSource(
        name: name,
        template: template,
        success: success ?? this.success,
        fail: fail ?? this.fail,
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'template': template,
        'success': success,
        'fail': fail,
      };

  static ParseSource? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final template = (raw['template'] ?? '').toString().trim();
    if (template.isEmpty) return null;
    final name = (raw['name'] ?? '').toString().trim();
    return ParseSource(
      name: name.isEmpty ? template : name,
      template: template,
      success: int.tryParse('${raw['success'] ?? 0}') ?? 0,
      fail: int.tryParse('${raw['fail'] ?? 0}') ?? 0,
    );
  }
}

/// 模板 + 原页地址 → 解析请求地址。占位 `{url}` 填编码后地址；
/// 无占位直接把编码后地址拼在模板末尾（`...?url=` 形态）。
String buildParseUrl(String template, String pageUrl) {
  final encoded = Uri.encodeComponent(pageUrl);
  if (template.contains('{url}')) {
    return template.replaceAll('{url}', encoded);
  }
  return '$template$encoded';
}

final RegExp _streamRe = RegExp(
  r'''https?://[^\s"'<>\\]+?\.(?:m3u8|mp4)(?:\?[^\s"'<>\\]*)?''',
  caseSensitive: false,
);

/// 从解析响应（HTML/JSON 两形态）嗅探直链：先解 `\/`、`&amp;`
/// 转义，m3u8 优先于 mp4，同类取第一条。嗅不到回空串。
String sniffStreamUrl(String body) {
  if (body.isEmpty) return '';
  final text = body.replaceAll(r'\/', '/').replaceAll('&amp;', '&');
  String firstMp4 = '';
  for (final match in _streamRe.allMatches(text)) {
    final url = match.group(0)!;
    if (url.toLowerCase().contains('.m3u8')) return url;
    if (firstMp4.isEmpty) firstMp4 = url;
  }
  return firstMp4;
}

/// 健康度排序：health 高的在前，同分保持用户原序（稳定排序）。
List<ParseSource> sortParseSourcesByHealth(List<ParseSource> sources) {
  final indexed = <(int, ParseSource)>[
    for (var i = 0; i < sources.length; i++) (i, sources[i]),
  ];
  indexed.sort((a, b) {
    final byHealth = b.$2.health.compareTo(a.$2.health);
    return byHealth != 0 ? byHealth : a.$1.compareTo(b.$1);
  });
  return [for (final entry in indexed) entry.$2];
}

typedef ParseFallbackFetcher = Future<String> Function(String url);

Future<String> _defaultFetcher(String url) async {
  final response = await http.get(
    Uri.parse(url),
    headers: const {
      'User-Agent':
          'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36',
    },
  );
  if (response.statusCode < 200 || response.statusCode >= 400) {
    throw StateError('解析源回 ${response.statusCode}');
  }
  return response.body;
}

class ParseFallbackStore {
  ParseFallbackStore({
    Future<SharedPreferences> Function()? prefsFactory,
    ParseFallbackFetcher? fetcher,
    this.timeout = kParseFallbackTimeout,
  })  : _prefsFactory = prefsFactory ?? SharedPreferences.getInstance,
        _fetcher = fetcher ?? _defaultFetcher;

  static final ParseFallbackStore instance = ParseFallbackStore();

  final Future<SharedPreferences> Function() _prefsFactory;
  final ParseFallbackFetcher _fetcher;
  final Duration timeout;

  Future<List<ParseSource>> load() async {
    final prefs = await _prefsFactory();
    final raw = prefs.getString(kParseFallbackSourcesKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final entry in decoded)
          if (ParseSource.fromJson(entry) case final source?) source,
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> save(List<ParseSource> sources) async {
    final prefs = await _prefsFactory();
    await prefs.setString(
      kParseFallbackSourcesKey,
      jsonEncode([for (final s in sources) s.toJson()]),
    );
  }

  /// 按健康度轮换解析 [pageUrl]，嗅到直链回地址并记成功；
  /// 逐源失败记失败切下一个；无源/全失败回空串（调用方回原错误）。
  Future<String> resolve(String pageUrl) async {
    if (!pageUrl.startsWith('http')) return '';
    final sources = await load();
    if (sources.isEmpty) return '';
    final ordered = sortParseSourcesByHealth(sources);
    final updated = {for (final s in sources) s.template: s};
    var result = '';
    for (final source in ordered) {
      try {
        final body = await _fetcher(buildParseUrl(source.template, pageUrl))
            .timeout(timeout);
        final url = sniffStreamUrl(body);
        if (url.isNotEmpty) {
          updated[source.template] =
              source.copyWith(success: source.success + 1);
          result = url;
          break;
        }
        updated[source.template] = source.copyWith(fail: source.fail + 1);
      } catch (_) {
        updated[source.template] = source.copyWith(fail: source.fail + 1);
      }
    }
    await save([
      for (final s in sources) updated[s.template] ?? s,
    ]);
    return result;
  }
}
