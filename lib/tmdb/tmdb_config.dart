/// 修仙版移植（2026-11-28，网盘多媒体页刮削补数）：自魔蚁 lib/tmdb/tmdb_config.dart
/// 原样搬入——该文件只依赖 http / shared_preferences 与本目录三件套，
/// 无魔蚁仓储/存储耦合。后续与魔蚁侧同名文件的差异以魔蚁为准回同步。
library;

import 'package:shared_preferences/shared_preferences.dart';

class TmdbConfig {
  const TmdbConfig({
    this.apiKey = '',
    this.apiBase = TmdbConfig.defaultApiBase,
    this.imageBase = TmdbConfig.defaultImageBase,
    this.language = 'zh-CN',
    this.workerBase = TmdbConfig.defaultWorkerBase,
    this.viaWorker = false,
  });

  static const String defaultApiBase = 'https://api.themoviedb.org';
  static const String defaultImageBase = 'https://image.tmdb.org/t/p';

  /// 免 key 化（2026-12-08）：服务端 tmdb-match Worker 地址，key 藏在
  /// Worker secret 里、App 不带 key（形态照 Yingxia，自研实现见
  /// tools/tmdb_match_worker/）。部署后把地址填这里发版即全员免填；
  /// 留空 = 不启用 Worker，走用户自填 key / 无 key 源现降级。
  static const String defaultWorkerBase = '';

  static const String keyApiKey = 'moyi_tmdb_api_key';
  static const String keyApiBase = 'moyi_tmdb_api_base';
  static const String keyImageBase = 'moyi_tmdb_image_base';
  static const String keyLanguage = 'moyi_tmdb_language';
  static const String keyWorkerBase = 'moyi_tmdb_worker_base';

  final String apiKey;
  final String apiBase;
  final String imageBase;
  final String language;

  /// Worker 地址（设置项可覆盖 [defaultWorkerBase]，空 = 不启用）。
  final String workerBase;

  /// 本次请求是否走 Worker 形态 URI（不带 api_key）。仅由
  /// [forWorker] 置位，不落盘。
  final bool viaWorker;

  bool get configured => apiKey.trim().isNotEmpty;

  /// 内置默认 key 池（2026-12-08 用户定版：公开帖流传的公用 key，
  /// 装上免填即用）。用户自填 key 优先覆盖；池内一枚失效/限流
  /// 自动轮换下一枚，全池失效降级无 key 源。长 token 为 Bearer
  /// 形态，走 Authorization 头（见 [authHeaders]）。
  static const List<String> builtinApiKeys = [
    '7507cde1025c02b8cf583894e7b30cc4',
    '009f8b725390d8bfb777e3f32223a217',
    'eyJhbGciOiJIUzI1NiJ9.eyJhdWQiOiJjOWI0ZTAxNGQxMWQyMjliZTEzZDJkNjFlMjJjY2Q1MiIsIm5iZiI6MTcxMTM3NjAxMC43MSwic3ViIjoiNjYwMTg2OGEwOTI5ZjYwMTY0OWJiOGQ3Iiwic2NvcGVzIjpbImFwaV9yZWFkIl0sInZlcnNpb24iOjF9.KvLtvKjTzmn1MnoLtbp-IR_-L52OsB6W7bsDNrbukW4',
  ];

  static bool isBearerToken(String key) => key.trim().startsWith('eyJ');

  /// 当前 apiKey 的鉴权头：长 token 走 Bearer，短 key 走 api_key
  /// 参数（见 [_authParams]），两者不混用。
  Map<String, String> get authHeaders => isBearerToken(apiKey)
      ? {'Authorization': 'Bearer ${apiKey.trim()}'}
      : const {};


  bool get workerConfigured => isValidHttpBase(workerBase.trim());

  /// TMDB 一档可用：Worker / 用户自填 key / 内置默认池任一即可。
  bool get available =>
      workerConfigured || configured || builtinApiKeys.isNotEmpty;

  TmdbConfig forWorker() => copyWith(viaWorker: true);

  static bool isValidHttpBase(String value) {
    final uri = Uri.tryParse(value.trim());
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  static bool isValidLanguage(String value) =>
      RegExp(r'^[a-z]{2}(-[A-Z]{2})?$').hasMatch(value.trim());

  static String normalizeBase(String value, String fallback) {
    final trimmed = value.trim();
    if (!isValidHttpBase(trimmed)) return fallback;
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  Uri get apiBaseUri => Uri.parse(normalizeBase(apiBase, defaultApiBase));

  Uri get workerBaseUri =>
      Uri.parse(normalizeBase(workerBase, defaultWorkerBase));

  Uri get imageBaseUri => Uri.parse(normalizeBase(imageBase, defaultImageBase));

  String get _language =>
      language.trim().isEmpty ? 'zh-CN' : language.trim();

  Map<String, String> get _authParams => {
    if (!isBearerToken(apiKey)) 'api_key': apiKey.trim(),
    'language': _language,
  };

  /// Worker 形态不带 api_key（key 在服务端 secret），路径与
  /// tools/tmdb_match_worker 路由表一一对齐。
  Map<String, String> get _workerParams => {'language': _language};

  Uri searchMultiUri(String query) => viaWorker
      ? workerBaseUri.replace(
          path: '/tmdb/search/multi',
          queryParameters: {..._workerParams, 'query': query, 'page': '1'},
        )
      : apiBaseUri.replace(
          path: '/3/search/multi',
          queryParameters: {..._authParams, 'query': query, 'page': '1'},
        );

  Uri detailUri(String mediaType, int tmdbId) => viaWorker
      ? workerBaseUri.replace(
          path: '/tmdb/$mediaType/$tmdbId',
          queryParameters: {
            ..._workerParams,
            'append_to_response': 'credits,images',
          },
        )
      : apiBaseUri.replace(
          path: '/3/$mediaType/$tmdbId',
          queryParameters: {
            ..._authParams,
            'append_to_response': 'credits,images',
          },
        );

  Uri seasonUri(int tmdbId, int seasonNumber) => viaWorker
      ? workerBaseUri.replace(
          path: '/tmdb/tv/$tmdbId/season/$seasonNumber',
          queryParameters: {..._workerParams},
        )
      : apiBaseUri.replace(
          path: '/3/tv/$tmdbId/season/$seasonNumber',
          queryParameters: {..._authParams},
        );

  Uri configurationUri() => viaWorker
      ? workerBaseUri.replace(
          path: '/tmdb/configuration',
          queryParameters: _workerParams,
        )
      : apiBaseUri.replace(
          path: '/3/configuration',
          queryParameters: _authParams,
        );

  String imageUrl(String? path, {String size = 'w500'}) {
    if (path == null || path.isEmpty) return '';
    // 无 key 刮削源（TVMaze/Bangumi）给的是绝对地址，原样返回，
    // 不拼 TMDB 图床前缀；TMDB 自身的相对路径才走下面拼装。
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return path;
    }
    if (!RegExp(r'^(w\d+|original)$').hasMatch(size)) return '';
    final base = imageBaseUri.toString();
    final clean = path.startsWith('/') ? path : '/$path';
    return '$base/$size$clean';
  }

  TmdbConfig copyWith({
    String? apiKey,
    String? apiBase,
    String? imageBase,
    String? language,
    String? workerBase,
    bool? viaWorker,
  }) => TmdbConfig(
    apiKey: apiKey ?? this.apiKey,
    apiBase: apiBase ?? this.apiBase,
    imageBase: imageBase ?? this.imageBase,
    language: language ?? this.language,
    workerBase: workerBase ?? this.workerBase,
    viaWorker: viaWorker ?? this.viaWorker,
  );

  Map<String, dynamic> toJson() => {
    'apiKey': apiKey,
    'apiBase': apiBase,
    'imageBase': imageBase,
    'language': language,
    'workerBase': workerBase,
  };

  factory TmdbConfig.fromJson(Map<String, dynamic> value) => TmdbConfig(
    apiKey: value['apiKey'] as String? ?? '',
    apiBase: normalizeBase(
      value['apiBase'] as String? ?? defaultApiBase,
      defaultApiBase,
    ),
    imageBase: normalizeBase(
      value['imageBase'] as String? ?? defaultImageBase,
      defaultImageBase,
    ),
    language: isValidLanguage(value['language'] as String? ?? '')
        ? (value['language'] as String)
        : 'zh-CN',
    workerBase: normalizeBase(
      value['workerBase'] as String? ?? defaultWorkerBase,
      defaultWorkerBase,
    ),
  );

  static Future<TmdbConfig> load([SharedPreferences? prefs]) async {
    final store = prefs ?? await SharedPreferences.getInstance();
    return TmdbConfig(
      apiKey: store.getString(keyApiKey) ?? '',
      apiBase: normalizeBase(
        store.getString(keyApiBase) ?? defaultApiBase,
        defaultApiBase,
      ),
      imageBase: normalizeBase(
        store.getString(keyImageBase) ?? defaultImageBase,
        defaultImageBase,
      ),
      language: isValidLanguage(store.getString(keyLanguage) ?? '')
          ? store.getString(keyLanguage)!
          : 'zh-CN',
      workerBase: normalizeBase(
        store.getString(keyWorkerBase) ?? defaultWorkerBase,
        defaultWorkerBase,
      ),
    );
  }

  Future<void> save([SharedPreferences? prefs]) async {
    final store = prefs ?? await SharedPreferences.getInstance();
    await store.setString(keyApiKey, apiKey.trim());
    await store.setString(keyApiBase, normalizeBase(apiBase, defaultApiBase));
    await store.setString(
      keyImageBase,
      normalizeBase(imageBase, defaultImageBase),
    );
    await store.setString(
      keyLanguage,
      isValidLanguage(language) ? language.trim() : 'zh-CN',
    );
    await store.setString(
      keyWorkerBase,
      normalizeBase(workerBase, defaultWorkerBase),
    );
  }
}
