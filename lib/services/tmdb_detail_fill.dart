import '../tmdb/tmdb_config.dart';
import '../tmdb/tmdb_metadata.dart';
import '../tmdb/tmdb_service.dart';

/// 影视详情 TMDB 补全结果。配置与元数据一起回页面，图片地址始终按
/// 网盘刮削共用的 [TmdbConfig] 拼装，不另存一套 key / 图床设置。
class TmdbDetailFill {
  const TmdbDetailFill({required this.config, required this.metadata});

  final TmdbConfig config;
  final TmdbMetadata metadata;

  String get posterUrl => metadata.posterUrl(config);
  String get backdropUrl => metadata.backdropUrl(config);

  List<String> get backdropUrls => [
    for (final path in metadata.backdropPaths)
      if (config.imageUrl(path, size: 'w780').isNotEmpty)
        config.imageUrl(path, size: 'w780'),
  ];

  String castAvatarUrl(TmdbCastMember member) =>
      config.imageUrl(member.profilePath, size: 'w185');

  /// 集下标 -> TMDB 集资料。只按集号/顺序组装，不改播放目录顺序；
  /// 配不上的集不硬塞别集的标题、时长或剧照。
  Map<int, TmdbEpisode> episodeMetaFor(List<String> episodeTitles) {
    final matched = matchTmdbEpisodes(episodeTitles, metadata.episodes);
    return {
      for (var i = 0; i < matched.length; i++)
        if (matched[i] != null) i: matched[i]!,
    };
  }

  Map<int, String> episodeStillsFor(List<String> episodeTitles) {
    final result = <int, String>{};
    for (final entry in episodeMetaFor(episodeTitles).entries) {
      final url = config.imageUrl(entry.value.stillPath, size: 'w500');
      if (url.isNotEmpty) result[entry.key] = url;
    }
    return result;
  }
}

typedef TmdbDetailConfigLoader = Future<TmdbConfig> Function();
typedef TmdbDetailMetadataLoader = Future<TmdbMetadata?> Function({
  required String title,
  String? year,
  String? typeHint,
  required TmdbConfig config,
});

/// 详情页专用入口：复用网盘刮削的 [TmdbService] 客户端与本地缓存，
/// 但收紧触发条件——成人/番号内容不查、任何失败都回 null 让详情页
/// 按站内资料照常显示。免填定版（2026-12-08）：内置默认 key 池
/// 兜底，用户自填 key 优先，Worker 可选。
class TmdbDetailFillService {
  TmdbDetailFillService({
    TmdbDetailConfigLoader? configLoader,
    TmdbDetailMetadataLoader? metadataLoader,
  }) : _configLoader = configLoader ?? (() => TmdbConfig.load()),
       _metadataLoader =
           metadataLoader ??
           (({required title, year, typeHint, required config}) =>
               TmdbService.instance.fetchMetadata(
                 title: title,
                 year: year,
                 typeHint: typeHint,
                 config: config,
               ));

  static final TmdbDetailFillService instance = TmdbDetailFillService();

  final TmdbDetailConfigLoader _configLoader;
  final TmdbDetailMetadataLoader _metadataLoader;

  Future<TmdbDetailFill?> load({
    required String title,
    String? year,
    String? category,
    int episodeCount = 0,
    bool adult = false,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty || adult || isAdultTmdbDetailTitle(cleanTitle)) {
      return null;
    }
    try {
      final config = await _configLoader();
      if (!config.available) return null;
      final metadata = await _metadataLoader(
        title: cleanTitle,
        year: normalizeTmdbDetailYear(year),
        typeHint: tmdbDetailTypeHint(
          category: category,
          title: cleanTitle,
          episodeCount: episodeCount,
        ),
        config: config,
      );
      if (metadata == null || metadata.tmdbId <= 0) return null;
      return TmdbDetailFill(config: config, metadata: metadata);
    } catch (_) {
      // 无效 key、超时、断网、脏数据都只是“没补到”，不挡详情页。
      return null;
    }
  }
}

bool isAdultTmdbDetailTitle(String value) {
  final text = value.trim();
  if (text.contains('🔞')) return true;
  return RegExp(
    r'成人|女优|番号|无码|有码|里番|jav|missav|jable',
    caseSensitive: false,
  ).hasMatch(text);
}

String? normalizeTmdbDetailYear(String? value) => yearFromText(value?.trim());

String? tmdbDetailTypeHint({
  String? category,
  required String title,
  int episodeCount = 0,
}) {
  final hinted = tmdbMediaTypeHint(category ?? '', title);
  if (hinted != null) return hinted;
  if (episodeCount > 1) return 'tv';
  if (episodeCount == 1) return 'movie';
  return null;
}

const _countryLabels = <String, String>{
  'CN': '内地',
  'HK': '香港',
  'TW': '台湾',
  'US': '美国',
  'GB': '英国',
  'JP': '日本',
  'KR': '韩国',
  'IN': '印度',
  'TH': '泰国',
  'FR': '法国',
  'DE': '德国',
  'CA': '加拿大',
  'AU': '澳大利亚',
};

String tmdbCountryLabel(String value) {
  final clean = value.trim();
  return _countryLabels[clean.toUpperCase()] ?? clean;
}

/// 参考图式集标题：`第1集 · 集标题`。TMDB 没给真标题或只给
/// “第 1 集”这类泛称时退回站内集名，不编造。
String tmdbEpisodeCardTitle({
  required int index,
  required String sourceTitle,
  TmdbEpisode? episode,
}) {
  final number = episode?.episodeNumber ?? index + 1;
  final name = episode?.name.trim() ?? '';
  final generic = RegExp(
    r'^(第\s*\d+\s*[集话回期]|episode\s*\d+|ep\.?\s*\d+)$',
    caseSensitive: false,
  ).hasMatch(name);
  if (name.isNotEmpty && !generic) return '第$number集 · $name';
  final source = sourceTitle.trim();
  return source.isEmpty ? '第$number集' : source;
}

String tmdbEpisodeCardSubtitle({
  required int index,
  TmdbEpisode? episode,
  String status = '',
}) {
  final parts = <String>[
    if ((episode?.runtime ?? 0) > 0) '${episode!.runtime}分钟',
    '第${episode?.episodeNumber ?? index + 1}集',
    if (status.isNotEmpty && status != '当前') status,
  ];
  return parts.join(' · ');
}
