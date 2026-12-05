// 挂载库作品详情页（2026-11-29 挂载库批，用户 21:02/21:05
// 两令）：
//
// - 进页先出 db 的四样（标题/封面/分类/播放链接）；四样之
//   外（演员/日期/评分/标签/剧照等）一律开页时从站点按需
//   补——db 里就算有别的值也不读（读取器根本不取）。
// - 总原则：只补缺的/坏的，好的不动。标题是哈希串/乱码、
//   封面为空/加载失败、播放链接点播时探活判死，才去站点取
//   回替换；取回值写进覆盖层（[MountedOverlayStore]），读
//   取优先于 db 原值，修过不再重取。
// - 播放链接判死 → 按番号走现行跨站索引链（与演员库详情
//   页同一套：kActressLineSources 并发搜＋测速）取现行链
//   接替换续播；无番号/站点也没有 → 中文说明，不假播。
// - 磁力集走磁力批的 MagnetLineLauncher（凡人口径只走 115
//   离线链，裁决 #8：P2P 不搬），与片库磁力同一入口。
// - 播放形态（2026-12-05 同查同改，用户令挂载作品走点播
//   区标准详情页口径）：起播在本页舞台内嵌播（Actress-
//   InlinePlayer，与演员库作品详情页同一组件），不再
//   push 独立播放页；全屏是内嵌播放器上的主动动作（借
//   用整页播放器、退出回本页续播）。此前本页是自造简易
//   页＋pushPlayer 跳播放页，与 DS 线被实锤的病同形。
// - 补全全程后台跑、不挡播放；全链失败时页面只缺信息、
//   不报错，播放照常。
// - 简介：现行站点补全链（JavDB 接口模型/CodeMeta）没有简
//   介字段——按「找不到留空不编造」，本页不设简介来源、
//   整区不出（覆盖层里预留了 synopsis 字段，将来链有了再
//   接）。信息来源清单见本批报告。

import 'dart:async';

import 'package:flutter/material.dart';

import '../models/media_item.dart' show Chapter;
import '../pages/kernel_player_page.dart' show KernelPlayerPage;
import '../services/cultivation.dart' show CultivationCategory;
import '../services/library_store.dart' show LibraryStore;
import '../services/local_media_proxy.dart' show LocalMediaProxy;
import '../services/native_player.dart' show NativePlayer;
import '../services/player_history.dart' show PlayerHistory;
import '../services/playback_resume.dart' show PlaybackResume;
import 'actress_adapter_repository.dart';
import 'actress_crosssite_probe.dart';
import 'actress_adapter_store.dart';
import 'actress_adapter_models.dart';
import 'actress_avatar.dart';
import 'actress_inline_player.dart';
import 'actress_magnet_enrich.dart';
import 'actress_magnet_play.dart';
import 'actress_models.dart';
import 'actress_online_detail.dart';
import 'actress_online_lines.dart';
import 'actress_online_parse.dart';
import 'actress_online_sources.dart';
import 'actress_play.dart';
import 'code_meta_section.dart';
import 'jav_code_meta.dart';
import 'javdb_api.dart';
import 'javdb_image.dart';
import 'mounted_library.dart';

typedef MountedCodeMetaLoader =
    Future<CodeMeta?> Function({
      required String dramaId,
      required String title,
      required String sourceId,
    });

typedef MountedStillsLoader =
    Future<List<String>> Function({
      required String code,
      JavdbApiClient? client,
    });

typedef MountedReplacementProbe =
    Future<List<ActressPlayCandidate>> Function(String avId);

typedef MountedPlayHandler =
    void Function(DramaDetail detail, int initialIndex);

/// 封面图（挂载库两页共用）：网络图＋占位；加载失败经
/// [onLoadError] 回报（详情页据此触发封面替换）。
class MountedCoverImage extends StatelessWidget {
  const MountedCoverImage({
    super.key,
    required this.url,
    this.onLoadError,
    this.iconSize = 30,
  });

  final String url;
  final VoidCallback? onLoadError;
  final double iconSize;

  Widget _placeholder(BuildContext context) => Container(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    alignment: Alignment.center,
    child: Icon(
      Icons.movie_outlined,
      size: iconSize,
      color: Theme.of(context).colorScheme.outline,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return _placeholder(context);
    // JavDB 图床的字节带加密、普通网络图组件解不出：走字
    // 节通道组件（自带解密与占位）。其余图床走网络图，失
    // 败经回调回报（详情页据此换站点海报）。
    if (trimmed.contains('jdbstatic.com')) {
      return JavdbImage(url: trimmed);
    }
    return Image.network(
      trimmed,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stack) {
        onLoadError?.call();
        return _placeholder(context);
      },
      loadingBuilder: (context, child, progress) =>
          progress == null ? child : _placeholder(context),
    );
  }
}

class MountedLibraryDetailPage extends StatefulWidget {
  const MountedLibraryDetailPage({
    super.key,
    required this.mountPath,
    required this.mountName,
    required this.item,
    required this.repository,
    required this.store,
    this.overlayStore,
    this.javdbClientFactory,
    this.codeMetaLoader,
    this.stillsLoader,
    this.replacementProbe,
    this.playProbe,
    this.magnetLauncher,
    this.onPlay,
    this.playerFactory,
  });

  final String mountPath;
  final String mountName;
  final MountedLibraryItem item;
  final AppRepository repository;
  final LocalStore store;

  // —— 测试注入口（生产走默认接线） ——
  final MountedOverlayStore? overlayStore;
  final JavdbApiClient Function()? javdbClientFactory;
  final MountedCodeMetaLoader? codeMetaLoader;
  final MountedStillsLoader? stillsLoader;
  final MountedReplacementProbe? replacementProbe;
  final MountedPlayProbe? playProbe;
  final MagnetLineLauncher? magnetLauncher;
  final MountedPlayHandler? onPlay;

  /// 内嵌播放器/全屏借用页的播放器工厂（测试注入；生产
  /// 缺省走真 NativePlayer，与作品详情页同口径）。
  final NativePlayer Function()? playerFactory;

  @override
  State<MountedLibraryDetailPage> createState() =>
      _MountedLibraryDetailPageState();
}

class _MountedLibraryDetailPageState extends State<MountedLibraryDetailPage> {
  MountedRowOverlay? _overlay;
  bool _playBusy = false;
  bool _magnetBusy = false;
  String _magnetStatus = '';
  bool _coverRepairStarted = false;
  String? _code;

  // —— 页内嵌播状态（2026-12-05 同查同改） ——
  /// 正在舞台里播的地址（已加工：带头线路经本地代理注册
  /// 成裸地址）；为空＝舞台还是海报态。
  String? _playingUrl;

  /// 正在播那一集的标识（历史条目的集键，与跳页时代
  /// pushPlayer 章节 itemId 同值＝集地址/候选集 id）。
  String? _playingEpisodeId;

  /// 正在播的历史键（与跳页时代 pushPlayer 的 bookId 同
  /// 值：'actress:'＋DramaDetail 的 drama.id），旧历史与
  /// 续播点不因改内嵌而丢。
  String? _playingBookId;

  /// 本次起播的续播点（读历史算出；全屏回来时按回读刷新）。
  Duration? _resumePosition;

  /// 页内起播后真报错时，判死换线只自动走一次（防循环）。
  bool _inlineReplaceTried = false;

  MountedOverlayStore get _overlayStore =>
      widget.overlayStore ?? MountedOverlayStore.instance;

  MountedLibraryItem get _item => widget.item.withOverlay(_overlay);
  String get _title => _item.displayTitle;
  String get _cover => _item.displayCover;
  List<MountedPlayEpisode> get _episodes => _item.episodes;

  @override
  void initState() {
    super.initState();
    _overlay = widget.item.overlay;
    _code = _resolveCode(_overlay);
    unawaited(_boot());
  }

  Future<void> _boot() async {
    if (_overlay == null) {
      final stored = await _overlayStore.read(
        widget.mountPath,
        widget.item.rowKey,
      );
      if (!mounted) return;
      if (stored != null) {
        setState(() {
          _overlay = stored;
          _code = _resolveCode(stored);
        });
      }
    }
    await _enrich();
  }

  String? _resolveCode(MountedRowOverlay? overlay) {
    final fromOverlay = overlay?.code.trim() ?? '';
    if (fromOverlay.isNotEmpty) return fromOverlay;
    final item = widget.item;
    return extractAvId(title: item.title, id: item.code, sourceId: item.code) ??
        extractAvId(title: overlay?.title ?? '', id: '', sourceId: '');
  }

  JavdbApiClient _client() =>
      widget.javdbClientFactory?.call() ?? JavdbApiClient();

  Future<CodeMeta?> _loadCodeMeta({
    required String title,
    required String sourceId,
  }) {
    final injected = widget.codeMetaLoader;
    if (injected != null) {
      return injected(
        dramaId: 'mounted:${widget.item.rowKey}',
        title: title,
        sourceId: sourceId,
      );
    }
    return loadCodeMetaForDrama(
      dramaId: 'mounted:${widget.item.rowKey}',
      title: title,
      sourceId: sourceId,
      dbCastLoader: (_) async => emptyDbCodeCast,
    );
  }

  // —— 按需补全：只补缺/坏且未查结的字段 ——

  Future<void> _enrich() async {
    final item = widget.item;
    var overlay = _overlay ?? const MountedRowOverlay();
    final settled = {...overlay.settled};
    var dirty = false;
    void mark(String field) {
      if (settled.add(field)) dirty = true;
    }

    final code = _code;
    final titleBroken =
        overlay.title == null && mountedTitleLooksBroken(item.title);
    final coverBroken =
        overlay.cover == null && mountedCoverLooksBroken(item.cover);
    final needJavdb =
        titleBroken ||
        coverBroken ||
        !settled.contains('date') ||
        !settled.contains('score') ||
        !settled.contains('tags') ||
        !settled.contains('stills') ||
        !settled.contains('extra') ||
        !settled.contains('cast');

    if (needJavdb) {
      final client = _client();
      final hit = await _findJavdbMovie(client, code, item.title);
      if (hit != null) {
        JavdbMovieExtra? extra;
        try {
          extra = await client.movieExtra(hit.id);
        } catch (_) {
          extra = null;
        }
        if (titleBroken) {
          final siteTitle = hit.title.trim();
          if (siteTitle.isNotEmpty && !mountedTitleLooksBroken(siteTitle)) {
            overlay = overlay.copyWith(title: siteTitle);
            dirty = true;
          }
        }
        if (coverBroken) {
          var poster = hit.coverUrl.trim();
          final extraPoster = (extra?.poster ?? '').trim();
          if (extraPoster.isNotEmpty) poster = extraPoster;
          if (poster.isNotEmpty && !mountedCoverLooksBroken(poster)) {
            overlay = overlay.copyWith(cover: poster);
            dirty = true;
          }
        }
        if (!settled.contains('date')) {
          if (hit.releaseDate.trim().isNotEmpty) {
            overlay = overlay.copyWith(dateText: hit.releaseDate.trim());
            dirty = true;
          }
          mark('date');
        }
        if (extra != null) {
          if (!settled.contains('score')) {
            final score = extra.score.trim();
            if (score.isNotEmpty) {
              overlay = overlay.copyWith(
                scoreText: extra.scoreCount > 0
                    ? '评分 $score（共 ${extra.scoreCount} 人评分）'
                    : '评分 $score',
              );
              dirty = true;
            }
            mark('score');
          }
          if (!settled.contains('tags')) {
            if (extra.tags.isNotEmpty) {
              overlay = overlay.copyWith(tags: extra.tags);
              dirty = true;
            }
            mark('tags');
          }
          if (!settled.contains('extra')) {
            if (extra.extraInfo.isNotEmpty) {
              overlay = overlay.copyWith(extraInfo: extra.extraInfo);
              dirty = true;
            }
            mark('extra');
          }
          if (!settled.contains('stills')) {
            final stills = <String>{
              ...extra.stills,
              ...hit.previewImages,
            }.where((url) => url.trim().isNotEmpty).toList();
            if (stills.isNotEmpty) {
              overlay = overlay.copyWith(stills: stills);
              dirty = true;
            }
            mark('stills');
          }
          if (!settled.contains('cast') && extra.actors.isNotEmpty) {
            overlay = overlay.copyWith(
              cast: [
                for (final actor in extra.actors)
                  (name: actor.name, avatar: actor.avatarUrl),
              ],
            );
            dirty = true;
            mark('cast');
          }
        }
      }
    }

    // 演员主链（与演员库/播放页补全同一套 CodeMeta 链，演
    // 员库已导入库不参与：dbCastLoader 传空实现）。
    if (!settled.contains('cast')) {
      CodeMeta? meta;
      try {
        meta = await _loadCodeMeta(
          title: overlay.title ?? item.title,
          sourceId: code ?? '',
        );
      } catch (_) {
        meta = null;
      }
      if (meta != null) {
        final cast = <({String name, String avatar})>[
          for (var i = 0; i < meta.female.length; i++)
            (
              name: meta.female[i],
              avatar: i < meta.femaleAvatars.length
                  ? meta.femaleAvatars[i]
                  : '',
            ),
          for (var i = 0; i < meta.male.length; i++)
            (
              name: meta.male[i],
              avatar: i < meta.maleAvatars.length ? meta.maleAvatars[i] : '',
            ),
        ];
        if (cast.isNotEmpty) {
          overlay = overlay.copyWith(cast: cast);
          dirty = true;
        }
        mark('cast');
        if (!settled.contains('date') && meta.year != null) {
          overlay = overlay.copyWith(dateText: '${meta.year}');
          dirty = true;
          mark('date');
        }
        if (!settled.contains('extra')) {
          final rows = <(String, String)>[
            if (meta.director.trim().isNotEmpty) ('导演', meta.director.trim()),
            if (meta.maker.trim().isNotEmpty) ('制作商', meta.maker.trim()),
          ];
          if (rows.isNotEmpty) {
            overlay = overlay.copyWith(extraInfo: rows);
            dirty = true;
          }
          mark('extra');
        }
      }
    }

    // 剧照补链（JavDB 详情页剧照，与详情页补全同一函数）。
    if (!settled.contains('stills') && code != null) {
      List<String> stills = const [];
      try {
        final injected = widget.stillsLoader;
        stills = injected != null
            ? await injected(code: code, client: _client())
            : await actressJavdbStillsSupplement(
                current: const [],
                code: code,
                client: _client(),
              );
      } catch (_) {
        stills = const [];
      }
      if (stills.isNotEmpty) {
        overlay = overlay.copyWith(stills: stills);
        dirty = true;
        mark('stills');
      }
    }

    if (dirty) {
      overlay = overlay.copyWith(settled: settled);
      await _overlayStore.write(widget.mountPath, widget.item.rowKey, overlay);
      if (!mounted) return;
      setState(() {
        _overlay = overlay;
        _code = _resolveCode(overlay);
      });
    }
  }

  /// 站点认亲：有番号按番号搜＋番号重合认亲；无番号按标题
  /// 搜＋标题归一等值/包含认亲（保守，宁缺勿错认）。
  Future<JavdbMovie?> _findJavdbMovie(
    JavdbApiClient client,
    String? code,
    String dbTitle,
  ) async {
    try {
      if (code != null && code.isNotEmpty) {
        final movies = await client.searchMovies(code);
        for (final movie in movies) {
          if (avCodeKeysOverlap(movie.number, code)) return movie;
        }
        return null;
      }
      final query = dbTitle.trim();
      if (query.isEmpty || mountedTitleLooksBroken(query)) return null;
      final movies = await client.searchMovies(query);
      final wanted = _normalizeForMatch(query);
      for (final movie in movies) {
        final got = _normalizeForMatch(movie.title);
        if (got.isEmpty) continue;
        if (got == wanted ||
            (wanted.length >= 8 &&
                (got.contains(wanted) || wanted.contains(got)))) {
          return movie;
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static String _normalizeForMatch(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u4e00-\u9fff]+'), '');

  /// 封面字段看着没坏、但图真加载失败时走这里：按番号/标
  /// 题去 JavDB 取海报替换（只跑一次，修过的不再折腾）。
  void _onCoverLoadError() {
    if (_coverRepairStarted || !mounted) return;
    if ((_overlay?.cover ?? '').isNotEmpty) return;
    _coverRepairStarted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_repairCoverFromSite());
    });
  }

  Future<void> _repairCoverFromSite() async {
    final client = _client();
    final hit = await _findJavdbMovie(client, _code, widget.item.title);
    if (hit == null) return;
    var poster = hit.coverUrl.trim();
    try {
      final extra = await client.movieExtra(hit.id);
      if (extra.poster.trim().isNotEmpty) {
        poster = extra.poster.trim();
      }
    } catch (_) {
      // 海报取不到就用搜索命中的封面。
    }
    if (poster.isEmpty || mountedCoverLooksBroken(poster)) return;
    final overlay = (_overlay ?? const MountedRowOverlay()).copyWith(
      cover: poster,
    );
    await _overlayStore.write(widget.mountPath, widget.item.rowKey, overlay);
    if (!mounted) return;
    setState(() => _overlay = overlay);
  }

  // —— 播放 ——

  /// 起播分发：测试注入了 onPlay 就走注入（旧测试缝）；
  /// 生产走页内嵌播——不再 push 独立播放页（2026-12-05
  /// 同查同改：挂载作品与演员库作品详情页同一内嵌口径）。
  void _dispatchPlay(DramaDetail detail, int initialIndex) {
    final handler = widget.onPlay;
    if (handler != null) {
      handler(detail, initialIndex);
      return;
    }
    unawaited(_startInline(detail, initialIndex));
  }

  /// 页内起播：经仓储 resolve 取可播地址（挂载集是直链、
  /// 直接回；候选集同理），带请求头的先经本地代理注册成
  /// 裸地址再递内嵌播放器（与作品详情页同一加工口径）。
  Future<void> _startInline(DramaDetail detail, int initialIndex) async {
    final episodes = detail.episodes;
    if (episodes.isEmpty) return;
    final index = initialIndex.clamp(0, episodes.length - 1);
    final episode = episodes[index];
    final PlaybackPlan plan;
    try {
      plan = await widget.repository.resolve(detail.drama, episode);
    } catch (_) {
      if (mounted) _snack('这条链接暂时取不到播放地址，请稍后再试');
      return;
    }
    if (!mounted) return;
    var url = plan.url;
    if (plan.headers.isNotEmpty) {
      url = await LocalMediaProxy.instance.register(
        targetUrl: plan.url,
        headers: plan.headers,
      );
    }
    if (!mounted) return;
    // 记忆播放：bookId 与跳页时代 pushPlayer 同键
    // （'actress:'＋drama.id），旧历史/续播不丢；续播点按
    // 统一判定读历史算（看完/开头几秒不续）。原同步口
    // resumeStartForScope 恒回 0、从来不是真续播源（真源
    // 一直是 PlayerHistory），改内嵌后直接读真源。
    final bookId = 'actress:${detail.drama.id}';
    Duration? resume;
    try {
      final saved = await PlayerHistory(LibraryStore.instance).load(bookId);
      resume = PlaybackResume.resumePositionFromEntry(saved);
    } catch (_) {
      // 历史读不到不挡起播：从头播。
    }
    if (!mounted) return;
    setState(() {
      _playingBookId = bookId;
      _playingEpisodeId = episode.id;
      _playingUrl = url;
      _resumePosition = resume;
    });
  }

  /// 内嵌播放进度回写历史（字段形与作品详情页的内嵌回写
  /// 一致）：退页再进、或全屏借用页回来，都按这条续播。
  void _saveInlineProgress(Duration position, Duration duration) {
    final bookId = _playingBookId;
    final episodeId = _playingEpisodeId;
    if (bookId == null || episodeId == null) return;
    final positionMs = position.inMilliseconds;
    final durationMs = duration.inMilliseconds > 0
        ? duration.inMilliseconds
        : positionMs;
    unawaited(
      PlayerHistory(LibraryStore.instance).save({
        'id': bookId,
        'kind': 'video',
        'title': _title,
        'bookId': bookId,
        'seriesId': bookId,
        'episodeId': episodeId,
        'chapterId': episodeId,
        'episode': 0,
        'progress': durationMs > 0 ? positionMs / durationMs : 0.0,
        'position': positionMs / 1000,
        'duration': durationMs / 1000,
        'maxScroll': durationMs / 1000,
        'cover': _cover,
        'time': DateTime.now().millisecondsSinceEpoch,
      }),
    );
  }

  /// 全屏（内嵌播放器上的主动动作）：先收掉内嵌面，借整
  /// 页播放器从当前进度续播；退出按历史回读位置回舞台续
  /// 播——与作品详情页 _openFullscreenPlayer 同法。
  Future<void> _openFullscreenPlayer(Duration position) async {
    final url = _playingUrl;
    final bookId = _playingBookId;
    final episodeId = _playingEpisodeId;
    if (url == null || bookId == null) return;
    setState(() => _playingUrl = null);
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => KernelPlayerPage(
          bookId: bookId,
          kind: 'video',
          title: _title,
          cover: _cover,
          eps: [
            Chapter(itemId: episodeId ?? bookId, title: _title, volumeName: ''),
          ],
          startIndex: 0,
          startPosition: position,
          openFullScreen: true,
          // 借来的全屏页：退出全屏直接退页，回本页恢复内嵌续播。
          popOnFullscreenExit: true,
          shortSeries: false,
          cultivationCategory: CultivationCategory.video,
          contentLoader: (_) async => {'video_url': url, 'key_hex': ''},
          playerFactory: widget.playerFactory,
        ),
      ),
    );
    if (!mounted) return;
    var back = position;
    try {
      final saved = await PlayerHistory(LibraryStore.instance).load(bookId);
      if (saved != null) {
        back = PlaybackResume.resumePositionFromEntry(saved) ?? Duration.zero;
      }
    } catch (_) {
      // 历史读不到就按进全屏前的位置续。
    }
    if (!mounted) return;
    setState(() {
      _playingUrl = url;
      _resumePosition = back;
    });
  }

  /// 页内起播后真报错：自动走一次既有判死换线链（起播前
  /// 探活只验首分片，播中失效靠这条兜）；换不到就留内嵌
  /// 播放器自身失败态（原因上屏＋「重试这条线路」），不
  /// 叠加弹错。一次性守卫防换线循环。
  void _onInlinePlaybackError(String message) {
    if (_inlineReplaceTried) return;
    _inlineReplaceTried = true;
    unawaited(_replaceDeadLink());
  }

  DramaDetail _episodesDetail(List<MountedPlayEpisode> urlEpisodes) {
    final code = _code;
    return DramaDetail(
      Drama(
        id: 'mounted:${widget.mountPath}|${widget.item.rowKey}',
        source: 'mounted',
        sourceId: widget.item.rowKey,
        title: _title,
        cover: _cover,
        category: widget.item.category,
        tags: [if (code != null && code.isNotEmpty) code],
      ),
      [
        for (var i = 0; i < urlEpisodes.length; i++)
          Episode({
            'id': urlEpisodes[i].url,
            'title': urlEpisodes[i].displayName,
            'direct': true,
          }, i + 1),
      ],
    );
  }

  Future<void> _playEpisode(int index) async {
    final episodes = _episodes;
    if (index < 0 || index >= episodes.length || _playBusy) return;
    // 手动点集：页内报错的自动换线额度重置（自动换线自己
    // 触发的那次起播不经这里，不会重置、防循环成立）。
    _inlineReplaceTried = false;
    final episode = episodes[index];
    if (episode.isMagnet) {
      await _playMagnet();
      return;
    }
    setState(() => _playBusy = true);
    try {
      final probe = widget.playProbe ?? defaultMountedPlayProbe;
      final verdict = await probe(episode.url);
      if (!mounted) return;
      if (verdict == false) {
        final replaced = await _replaceDeadLink();
        if (!mounted) return;
        if (!replaced) {
          _snack(
            _code == null
                ? '这条播放链接已经失效，这部作品没有番号，没法去站点找新链接'
                : '这条播放链接已经失效，站点那边也没找到新链接',
          );
        }
        return;
      }
      final urlEpisodes = [
        for (final row in _episodes)
          if (!row.isMagnet) row,
      ];
      final urlIndex = urlEpisodes.indexOf(episode);
      _dispatchPlay(_episodesDetail(urlEpisodes), urlIndex < 0 ? 0 : urlIndex);
    } finally {
      if (mounted) setState(() => _playBusy = false);
    }
  }

  /// 死链替换：按番号走跨站索引链（与演员库详情页同一套
  /// 并发搜＋测速），最快的一条接管：它的播放集写进覆盖
  /// 层作替换值（下次直接用新链接），本次直接起播。
  Future<bool> _replaceDeadLink() async {
    final code = _code;
    if (code == null || code.isEmpty) return false;
    List<ActressPlayCandidate> candidates;
    try {
      final probe = widget.replacementProbe ?? _defaultReplacementProbe;
      candidates = await probe(code);
    } catch (_) {
      return false;
    }
    if (candidates.isEmpty) return false;
    final sorted = [...candidates]
      ..sort((a, b) => (a.probeMs ?? 1 << 30).compareTo(b.probeMs ?? 1 << 30));
    final best = sorted.first;
    final newEpisodes = [
      for (final episode in best.detail.episodes)
        MountedPlayEpisode(
          name: episode.title,
          url: episode.id,
          sourceLabel: best.detail.drama.source,
        ),
    ].where((episode) => episode.url.trim().isNotEmpty).toList();
    if (newEpisodes.isEmpty) return false;
    final overlay = (_overlay ?? const MountedRowOverlay()).copyWith(
      playEpisodes: newEpisodes,
      code: code,
    );
    await _overlayStore.write(widget.mountPath, widget.item.rowKey, overlay);
    if (mounted) setState(() => _overlay = overlay);
    _dispatchPlay(best.detail, best.episodeIndex);
    return true;
  }

  /// 生产口径的跨站探活：照演员库详情页 _probeOnlineLine-
  /// Candidates/_probeOnlineSourceLine 同构——按线路行序
  /// 并发按番号搜、命中取流、整段耗时即测速值。
  Future<List<ActressPlayCandidate>> _defaultReplacementProbe(
    String avId,
  ) async {
    final client = ActressOnlineClient();
    final ordered = <ActressOnlineSource>[
      for (final id in kActressLineDisplayOrder)
        for (final source in kActressLineSources)
          if (source.id == id) source,
    ];
    final results = await Future.wait([
      for (final source in ordered) _probeOneSource(source, avId, client),
    ]);
    return [for (final result in results) ?result];
  }

  Future<ActressPlayCandidate?> _probeOneSource(
    ActressOnlineSource source,
    String avId,
    ActressOnlineClient client,
  ) async {
    final watch = Stopwatch()..start();
    final List<OnlineVideoCard> cards;
    try {
      cards = await source.fetchCards(
        primaryId: source.defaultPrimaryId,
        secondaryId: source.defaultSecondaryId,
        query: avId,
        page: 1,
        fetch: client.get,
        postJsonFetch: client.postJson,
      );
    } catch (_) {
      return null;
    }
    try {
      OnlineVideoCard? hit;
      for (final card in cards) {
        if (actressOnlineCardMatches(source: source, card: card, code: avId)) {
          hit = card;
          break;
        }
      }
      if (hit == null) return null;
      final play = await source.resolvePlay(hit, fetch: client.get);
      if (play.streamUrl.trim().isEmpty) return null;
      final built = actressOnlinePlayDetail(
        source: source,
        card: hit,
        play: play,
      );
      return ActressPlayCandidate(
        detail: built.detail,
        episodeIndex: 0,
        probeMs: watch.elapsedMilliseconds,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _playMagnet() async {
    if (_magnetBusy) return;
    _inlineReplaceTried = false;
    final magnets = [
      for (final episode in _episodes)
        if (episode.isMagnet) episode.url,
    ];
    if (magnets.isEmpty) return;
    setState(() {
      _magnetBusy = true;
      _magnetStatus = '正在准备磁力播放…';
    });
    try {
      final launcher =
          widget.magnetLauncher ??
          MagnetLineLauncher(
            gateway: actressPan115GatewayOf(widget.repository),
          );
      final outcome = await launcher.play(
        code: _code ?? '',
        magnetUrls: magnets,
        onStatus: (status) {
          if (mounted) setState(() => _magnetStatus = status);
        },
      );
      if (!mounted) return;
      switch (outcome.kind) {
        case MagnetLineOutcomeKind.drive:
          final drive = outcome.driveOutcome;
          if (drive == null) {
            _snack('磁力暂时播不了，请稍后再试');
          } else {
            switch (drive.kind) {
              case MagnetPlayOutcomeKind.playable:
                _dispatchPlay(
                  DramaDetail(
                    Drama(
                      id: 'mounted-magnet:${widget.item.rowKey}',
                      source: 'pan115',
                      sourceId: widget.item.rowKey,
                      title: _title,
                      cover: _cover,
                    ),
                    [
                      Episode({
                        'id': drive.url,
                        'title': '正片',
                        'direct': true,
                        'headers': drive.headers,
                      }, 1),
                    ],
                  ),
                  0,
                );
              case MagnetPlayOutcomeKind.needsLogin:
                _snack('115 网盘还没登录：去「网盘」页登录 115 后再点磁力就能播');
              case MagnetPlayOutcomeKind.submitted:
              case MagnetPlayOutcomeKind.downloading:
              case MagnetPlayOutcomeKind.failed:
                _snack(drive.message);
            }
          }
        case MagnetLineOutcomeKind.failed:
          _snack(outcome.message);
      }
    } finally {
      if (mounted) {
        setState(() {
          _magnetBusy = false;
          _magnetStatus = '';
        });
      }
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // —— 界面 ——

  /// 第一条可点播（非磁力）集的下标；没有点播集（纯磁力
  /// 作品）回 -1、舞台不出播放键（磁力从集列表起）。
  int get _firstUrlEpisodeIndex {
    final episodes = _episodes;
    for (var i = 0; i < episodes.length; i++) {
      if (!episodes[i].isMagnet) return i;
    }
    return -1;
  }

  /// 海报/播放器舞台（钉顶，与作品详情页同式）：未起播是
  /// 封面（按海报框居中完整显示）＋正中播放键；起播后原
  /// 地换成内嵌播放器，播放就在本页里发生、不跳页。
  Widget _stage() {
    final playingUrl = _playingUrl;
    return AspectRatio(
      key: const ValueKey('mounted-stage'),
      aspectRatio: 16 / 10,
      child: playingUrl != null
          ? ActressInlinePlayer(
              key: ValueKey('mounted-inline-$_playingEpisodeId-$playingUrl'),
              url: playingUrl,
              poster: _cover,
              title: _code ?? _title,
              playerFactory: widget.playerFactory,
              onPlaybackError: _onInlinePlaybackError,
              onFullscreen: (position) =>
                  unawaited(_openFullscreenPlayer(position)),
              onProgressReport: _saveInlineProgress,
              startPosition: _resumePosition,
            )
          : Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                ),
                Center(
                  child: AspectRatio(
                    aspectRatio: 2 / 3,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: MountedCoverImage(
                        url: _cover,
                        onLoadError: _onCoverLoadError,
                        iconSize: 44,
                      ),
                    ),
                  ),
                ),
                if (_firstUrlEpisodeIndex >= 0)
                  Center(
                    child: Material(
                      color: Colors.black45,
                      shape: const CircleBorder(),
                      child: IconButton(
                        key: const ValueKey('mounted-stage-play'),
                        icon: const Icon(
                          Icons.play_arrow,
                          color: Colors.white,
                          size: 34,
                        ),
                        onPressed: _playBusy
                            ? null
                            : () => unawaited(
                                _playEpisode(_firstUrlEpisodeIndex),
                              ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final overlay = _overlay ?? const MountedRowOverlay();
    final episodes = _episodes;
    final code = _code;
    return Scaffold(
      appBar: AppBar(title: Text('挂载库 · ${widget.mountName}')),
      body: ListView(
        padding: const EdgeInsets.only(top: 12, bottom: 32),
        children: [
          // 舞台整宽（与作品详情页同式：内嵌播放器控制栏在
          // 窄舞台里会溢出，舞台不吃正文的 16 边距）。
          _stage(),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _title,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (widget.item.category.isNotEmpty)
                      _chip(widget.item.category),
                    if (code != null && code.isNotEmpty) _chip(code),
                    const _MountedBadge(),
                  ],
                ),
                if (overlay.scoreText.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(overlay.scoreText),
                ],
                if (overlay.dateText.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text('发行日期：${overlay.dateText}'),
                ],
                const SizedBox(height: 20),
                const Text(
                  '播放',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                if (episodes.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('这个作品没有播放链接'),
                  )
                else
                  for (var i = 0; i < episodes.length; i++)
                    ListTile(
                      key: ValueKey('mounted-episode-$i'),
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        episodes[i].isMagnet
                            ? Icons.link
                            : Icons.play_circle_outline,
                      ),
                      title: Text(episodes[i].displayName),
                      subtitle: episodes[i].isMagnet
                          ? const Text('磁力播放（引擎直播 / 115 离线）')
                          : (episodes[i].sourceLabel.isNotEmpty
                                ? Text(episodes[i].sourceLabel)
                                : null),
                      trailing: (_playBusy || _magnetBusy)
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : null,
                      onTap: () => unawaited(_playEpisode(i)),
                    ),
                if (_magnetStatus.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(_magnetStatus),
                  ),
                if (overlay.extraInfo.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  for (final row in overlay.extraInfo)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text('${row.$1}：${row.$2}'),
                    ),
                ],
                if (overlay.tags.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Text(
                    '标签',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [for (final tag in overlay.tags) _chip(tag)],
                  ),
                ],
                if (overlay.cast.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const Text(
                    '演员',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 92,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: overlay.cast.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (context, index) {
                        final person = overlay.cast[index];
                        return SizedBox(
                          width: 64,
                          child: Column(
                            children: [
                              ClipOval(
                                child: SizedBox(
                                  width: 56,
                                  height: 56,
                                  child: ActressAvatarImage(
                                    name: person.name,
                                    candidates: [person.avatar],
                                    // 头像是站点链刚取回的现行地址，不再
                                    // 按名查册（查册会碰女优库/名册那套，
                                    // 挂载库与之分开）。
                                    lookup: false,
                                    placeholder: Container(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.surfaceContainerHighest,
                                      alignment: Alignment.center,
                                      child: const Icon(Icons.person_outline),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                person.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
                if (overlay.stills.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const Text(
                    '剧照',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 6,
                          crossAxisSpacing: 6,
                          childAspectRatio: 4 / 3,
                        ),
                    itemCount: overlay.stills.length,
                    itemBuilder: (context, index) =>
                        JavdbImage(url: overlay.stills[index]),
                  ),
                ],
                if (overlay.synopsis.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const Text(
                    '简介',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Text(overlay.synopsis),
                ],
                const SizedBox(height: 24),
                Text(
                  '挂载库：分类、标题、封面、播放链接取自这个数据库，'
                  '其余信息打开时从站点补；哪样坏了才换哪样，好的不动。'
                  '播放就在本页里播，点全屏才进整页播放器。',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(text, style: const TextStyle(fontSize: 12)),
  );
}

class _MountedBadge extends StatelessWidget {
  const _MountedBadge();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.primaryContainer,
      borderRadius: BorderRadius.circular(999),
    ),
    child: const Text('挂载库', style: TextStyle(fontSize: 12)),
  );
}
