import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'episode_frame_hls.dart';

/// 选集预览截帧：把某一集的流交给系统解复用器，在片头附近截一帧，缩到
/// 360 宽压成 JPEG 落到应用缓存目录，返回**本地文件路径**。
///
/// 用途只有一个：影视区选集瓦片的第三档图源。站目录里没有每集图、TMDB
/// 也刮不到剧照时，这些格子以前只能画集号——用户看到的就是「一排数字」。
/// 截帧之后每一格是这一集真正的画面，几十集也各不相同。
///
/// 设计口径：
/// - **进程内去重 + 落盘缓存**：同一集只截一次；键是「站|剧|集」，文件按
///   键的 sha1 命名，杀进程重进也命中；
/// - **并发闸 2**：同时最多两路开流，其余排队，避免一部 100 集的剧一次把
///   网络打满（原生侧另有一个 2 线程池兜底）；
/// - **失败记 3 分钟**：这一集取不到就退集号格，3 分钟内不再重试，免得每次
///   滑回来都白开一次流；隔几分钟再回来会重试（12.63：以前是 10 分钟 + 页面
///   一次性标记，一次失败就等于这一页永远数字格）；
/// - **平台不支持就整条链路关掉**：只有原生通道报 supported 才排任务，桌面
///   与网页端静默退化成集号格；
/// - 全部吞错，永不影响选集本身。
class EpisodeFrameCapture {
  EpisodeFrameCapture._();

  static final EpisodeFrameCapture instance = EpisodeFrameCapture._();

  static const MethodChannel _channel = MethodChannel('fqapp/episode_still');

  /// 同时进行的截帧路数。
  static const int maxConcurrent = 2;

  /// 单集截帧的总超时（含取流与解帧）。
  static const Duration timeout = Duration(seconds: 30);

  /// 失败后的冷却：这段时间内同一集不再重试。
  static const Duration retryAfter = Duration(minutes: 3);

  /// 键 → 本地文件路径。
  final Map<String, String> _done = {};

  /// 键 → 进行中的任务（同一集被重复请求时直接复用这个 Future）。
  final Map<String, Future<String?>> _inflight = {};

  /// 键 → 最近失败时间。
  final Map<String, DateTime> _failedAt = {};

  int _running = 0;
  final List<Completer<void>> _waiting = [];

  bool? _supported;

  /// 缓存目录（截帧文件），第一次用到时才建。
  Directory? _dir;

  /// 原生通道是否支持。不支持时调用方不该进剧照版式。
  Future<bool> isSupported() async {
    final cached = _supported;
    if (cached != null) return cached;
    try {
      final ok = await _channel.invokeMethod<bool>('supported') ?? false;
      _supported = ok;
      return ok;
    } catch (_) {
      _supported = false;
      return false;
    }
  }

  /// 已经截好的本地路径（同步查，供 build 直接用）。
  String? cachedPath(String key) => _done[key];

  /// 批量放进已完成缓存（页面重建时把已截好的塞回来）。
  void prime(Map<String, String> known) => _done.addAll(known);

  /// 截这一集的一帧，返回本地文件路径；失败返回 null，不抛错。
  ///
  /// [key] 是缓存键（站|剧|集），[url] 是这一集的播放地址（可能是站客户端
  /// 映射过的本地代理地址），[headers] 是取流时站要求的请求头，
  /// [originalUrl] 是代理映射前的上游地址——HLS 采样要的是真源，代理只
  /// 服务播放器那条链路。
  Future<String?> capture({
    required String key,
    required String url,
    Map<String, String> headers = const {},
    String originalUrl = '',
  }) {
    if (url.isEmpty && originalUrl.isEmpty) return Future<String?>.value();
    final memo = _done[key];
    if (memo != null) return Future<String?>.value(memo);
    final pending = _inflight[key];
    if (pending != null) return pending;
    final failedAt = _failedAt[key];
    if (failedAt != null && DateTime.now().difference(failedAt) < retryAfter) {
      return Future<String?>.value();
    }
    final future = _run(
      key: key,
      url: url,
      headers: headers,
      originalUrl: originalUrl,
    );
    _inflight[key] = future;
    return future.whenComplete(() => _inflight.remove(key));
  }

  /// 三条腿依次上，哪条先出图用哪条：
  ///
  /// 1. **HLS 采样**：dart:io 拉首个可解分片（AES-128 在 Dart 里解、fMP4
  ///    连 init 段）落成本地文件，再让原生解本地文件——m3u8 站几乎全走这条，
  ///    这也是选集整排数字格的真正修法（系统解码器对 m3u8 直连普遍回 null）；
  /// 2. **原生直连上游地址**：渐进式 mp4 / 少数机型的 HLS 直连；
  /// 3. **原生直连本地代理地址**：源只认本地代理那头信息时兜底。
  Future<String?> _run({
    required String key,
    required String url,
    Map<String, String> headers = const {},
    String originalUrl = '',
  }) async {
    await _acquire();
    String? samplePath;
    try {
      final upstream = originalUrl.isNotEmpty ? originalUrl : url;
      Uint8List? bytes;
      samplePath = await EpisodeHlsSample.sample(
        url: upstream,
        headers: headers,
        // 采样只是三条腿里的第一条：拉不动就赶紧退原生直连，
        // 别让某一集把并发闸占满 20 多秒。
        timeout: const Duration(seconds: 10),
      );
      if (samplePath != null) {
        bytes = await _grabNative(url: samplePath, headers: const {});
        _deleteQuietly(samplePath);
      }
      if (bytes == null || bytes.isEmpty) {
        bytes = await _grabNative(url: upstream, headers: headers);
      }
      if ((bytes == null || bytes.isEmpty) && url != upstream) {
        bytes = await _grabNative(url: url, headers: headers);
      }
      if (bytes == null || bytes.isEmpty) {
        _failedAt[key] = DateTime.now();
        return null;
      }
      final file = File('${(await _cacheDir()).path}/${_fileKey(key)}.jpg');
      await file.writeAsBytes(bytes, flush: false);
      _failedAt.remove(key);
      _done[key] = file.path;
      return file.path;
    } catch (_) {
      _failedAt[key] = DateTime.now();
      return null;
    } finally {
      if (samplePath != null) _deleteQuietly(samplePath);
      _release();
    }
  }

  /// 走原生通道解一帧（本地文件或 http 地址都行）。
  Future<Uint8List?> _grabNative({
    required String url,
    Map<String, String> headers = const {},
  }) async {
    try {
      final bytes = await _channel
          .invokeMethod<Uint8List?>('capture', <String, Object?>{
            'url': url,
            'headers': headers,
            'atMs': 0,
            'maxWidth': 360,
          })
          .timeout(timeout);
      if (bytes == null || bytes.isEmpty) return null;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static void _deleteQuietly(String path) {
    try {
      final file = File(path);
      if (file.existsSync()) file.deleteSync();
    } catch (_) {
      // 临时样本清不掉无所谓，缓存目录会自己滚。
    }
  }

  Future<Directory> _cacheDir() async {
    final cached = _dir;
    if (cached != null) return cached;
    Directory base;
    try {
      base = await getApplicationCacheDirectory();
    } catch (_) {
      base = Directory.systemTemp;
    }
    final dir = Directory('${base.path}/episode_frames');
    if (!await dir.exists()) {
      try {
        await dir.create(recursive: true);
      } catch (_) {
        // 建不出来就走临时目录，截帧失败也不影响选集。
      }
    }
    _dir = dir;
    return dir;
  }

  static String _fileKey(String key) =>
      sha1.convert(key.codeUnits).toString();

  Future<void> _acquire() async {
    if (_running < maxConcurrent) {
      _running++;
      return;
    }
    final waiter = Completer<void>();
    _waiting.add(waiter);
    await waiter.future;
  }

  void _release() {
    if (_waiting.isNotEmpty) {
      final next = _waiting.removeAt(0);
      if (!next.isCompleted) next.complete();
      return;
    }
    if (_running > 0) _running--;
  }

  /// 测试/切换站点时清空内存态（不动磁盘缓存）。
  void resetForTest() {
    _done.clear();
    _inflight.clear();
    _failedAt.clear();
    _running = 0;
    _waiting.clear();
    _supported = null;
    _dir = null;
  }
}
