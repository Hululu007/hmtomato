import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:pointycastle/export.dart'
    show AESEngine, CBCBlockCipher, KeyParameter, ParametersWithIV;

/// 选集预览截帧的 HLS 采样器（2026-12-63）。
///
/// 为什么要有这一层：系统 `MediaMetadataRetriever` 吃的是本地文件/渐进式
/// MP4，对 **m3u8 分片流**基本靠不住（NuPlayer 里 HLS 的截帧支持随厂商
/// 内核变，多数机型 `getFrameAtTime` 直接回 null），再叠上「站方要
/// Referer/UA、分片还是 AES-128 加密」这两条，原生直连几乎必败——用户
/// 看到的就是整排集号格（截图事故：1–8 集全是数字）。
///
/// 这里换一条路：**用 App 自己的 HTTP 栈（dart:io，不受系统明文策略和
/// 解码器实现影响）把第一个可解分片整段拉下来**，AES-128 就在 Dart 里
/// 解密、fMP4 就连 init 段，落成本地临时文件，再让原生解这个本地文件
/// 截一帧。本地 .ts / 片段 mp4 是系统解复用器最稳的输入，截帧成功率与
/// 「能不能播」脱钩。
///
/// 口径：
/// - 只取**一个**分片（默认挑第 2 段，避开片头广告位），单片限 12 MB；
/// - 分片 / 清单 / 密钥各 15 秒超时，整体由调用方 30 秒兜底；
/// - `SAMPLE-AES`（真 DRM）解不了就如实返回失败，由调用方退回原生直连；
/// - 全吞错，绝不抛到 UI。
class EpisodeHlsSample {
  EpisodeHlsSample._();

  /// 单个分片的大小上限。
  static const int maxSegmentBytes = 12 * 1024 * 1024;

  /// 清单（m3u8）文本上限。
  static const int maxPlaylistBytes = 2 * 1024 * 1024;

  /// 单次请求超时。
  static const Duration requestTimeout = Duration(seconds: 15);

  static HttpClient? _client;

  static HttpClient get _http {
    final cached = _client;
    if (cached != null) return cached;
    final client = HttpClient()
      ..connectionTimeout = requestTimeout
      ..autoUncompress = true
      ..userAgent = 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36';
    _client = client;
    return client;
  }

  /// 抽一分片落盘。返回本地文件路径；不是 HLS / 抽不出来都回 null。
  ///
  /// [url] 用**上游原始地址**（别用本地代理地址：代理只服务播放器那条
  /// 链路，这里要的是真源）。
  static Future<String?> sample({
    required String url,
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final target = Uri.tryParse(url);
    if (target == null || !target.hasScheme) return null;
    try {
      return await _sample(
        target: target,
        headers: headers,
      ).timeout(timeout, onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _sample({
    required Uri target,
    required Map<String, String> headers,
  }) async {
    final head = await _fetchBytes(
      target,
      headers: headers,
      limit: maxPlaylistBytes,
      sniffPlaylist: true,
    );
    if (head == null) return null;
    if (!_isPlaylistBytes(head)) return null;
    var playlist = parsePlaylist(_decodeText(head), target);

    // 多码率主清单：挑一路子清单再拉。
    var guard = 0;
    while (playlist.variants.isNotEmpty && playlist.segments.isEmpty) {
      if (guard++ > 2) return null;
      final variant = playlist.variants.first;
      final sub = await _fetchBytes(
        variant,
        headers: headers,
        limit: maxPlaylistBytes,
        sniffPlaylist: true,
      );
      if (sub == null || !_isPlaylistBytes(sub)) return null;
      playlist = parsePlaylist(_decodeText(sub), variant);
    }
    if (playlist.segments.isEmpty) return null;

    // 挑分片：优先第 2 段（避开片头广告/台标），退第 1 段，再退最后一段。
    final total = playlist.segments.length;
    final order = <int>[
      if (total > 1) 1,
      0,
      if (total > 2) total - 1,
    ];
    for (final index in order) {
      if (index < 0 || index >= total) continue;
      final segment = playlist.segments[index];
      final key = segment.key;
      if (key != null && !key.isAes128) {
        // SAMPLE-AES / DRM：解不了，交给调用方走原生直连。
        return null;
      }
      final bytes = await _fetchSegment(
        segment.uri,
        headers: headers,
        rangeStart: segment.rangeStart,
        rangeLength: segment.rangeLength,
      );
      if (bytes == null || bytes.isEmpty) continue;
      var payload = bytes;
      if (key != null && key.isAes128) {
        final keyBytes = key.uri == null
            ? null
            : await _fetchBytes(key.uri!, headers: headers, limit: 64);
        if (keyBytes == null || keyBytes.length < 16) continue;
        final iv = key.iv ?? _defaultIv(segment.sequence);
        payload = aes128CbcDecrypt(
          keyBytes.sublist(0, 16),
          iv,
          payload,
        );
        if (payload.isEmpty) continue;
      }
      var initBytes = Uint8List(0);
      if (playlist.mapUri != null) {
        final map = await _fetchSegment(
          playlist.mapUri!,
          headers: headers,
          rangeStart: playlist.mapRangeStart,
          rangeLength: playlist.mapRangeLength,
        );
        if (map == null) continue;
        initBytes = map;
      }
      final path = await _writeSample(
        payload: payload,
        init: initBytes,
        fragmented: playlist.mapUri != null,
      );
      if (path != null) return path;
    }
    return null;
  }

  /// 分片落盘：fMP4 要 init + 媒体段拼一起，TS 直接写。
  static Future<String?> _writeSample({
    required Uint8List payload,
    required Uint8List init,
    required bool fragmented,
  }) async {
    Directory dir;
    try {
      final base = await getApplicationCacheDirectory();
      dir = Directory('${base.path}/episode_samples');
    } catch (_) {
      dir = Directory('${Directory.systemTemp.path}/episode_samples');
    }
    try {
      if (!await dir.exists()) await dir.create(recursive: true);
    } catch (_) {
      return null;
    }
    final name =
        'sample_${DateTime.now().microsecondsSinceEpoch}'
        '${fragmented ? '.mp4' : '.ts'}';
    final file = File('${dir.path}/$name');
    try {
      final sink = file.openWrite();
      if (init.isNotEmpty) sink.add(init);
      sink.add(payload);
      await sink.flush();
      await sink.close();
      if (!await file.exists() || await file.length() <= 0) return null;
      return file.path;
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List?> _fetchSegment(
    Uri uri, {
    required Map<String, String> headers,
    int? rangeStart,
    int? rangeLength,
  }) async {
    final extra = <String, String>{};
    if (rangeStart != null && rangeLength != null && rangeLength > 0) {
      extra['Range'] = 'bytes=$rangeStart-${rangeStart + rangeLength - 1}';
    }
    final fetched = await _fetchBytes(
      uri,
      headers: {...headers, ...extra},
      limit: maxSegmentBytes,
    );
    return fetched;
  }

  static Future<Uint8List?> _fetchBytes(
    Uri uri, {
    required Map<String, String> headers,
    required int limit,
    bool sniffPlaylist = false,
  }) async {
    HttpClientRequest? request;
    try {
      request = await _http.getUrl(uri).timeout(requestTimeout);
      request.followRedirects = true;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      headers.forEach((name, value) {
        if (name.trim().isEmpty || value.isEmpty) return;
        try {
          request!.headers.set(name, value);
        } catch (_) {
          // 个别非法头名（空格/中文）会让 set 抛错，跳过即可。
        }
      });
      final response = await request.close().timeout(requestTimeout);
      final status = response.statusCode;
      if (status < 200 || status >= 400) {
        // Range 越界/不支持时退回整段拉一次。
        await response.drain<void>().catchError((_) {});
        return null;
      }
      final out = BytesBuilder(copy: true);
      var total = 0;
      var sniffed = false;
      // await for 在 return 时会自动取消订阅：非清单的第一个块就断开，
      // 不会为了「判是不是 m3u8」白拉一个视频分片。
      await for (final chunk in response.timeout(requestTimeout)) {
        if (chunk.isEmpty) continue;
        out.add(chunk);
        total += chunk.length;
        if (sniffPlaylist && !sniffed && total >= 16) {
          sniffed = true;
          // 不是清单（是视频分片）就当场断开，不为「判类型」白拉一个分片。
          if (!_isPlaylistBytes(out.toBytes())) return null;
        }
        if (total >= limit) break;
      }
      if (total == 0) return null;
      final bytes = out.toBytes();
      if (sniffPlaylist && !_isPlaylistBytes(bytes)) return null;
      return bytes.length > limit
          ? Uint8List.sublistView(bytes, 0, limit)
          : bytes;
    } catch (_) {
      return null;
    } finally {
      try {
        request?.abort();
      } catch (_) {
        // 已完成的请求 abort 会抛，忽略。
      }
    }
  }

  static bool _isPlaylistBytes(Uint8List bytes) {
    final head = _decodeText(bytes.take(16).toList(growable: false));
    return head.contains('#EXTM3U');
  }

  static String _decodeText(List<int> bytes) {
    try {
      return utf8.decode(bytes, allowMalformed: true);
    } catch (_) {
      return latin1.decode(bytes, allowInvalid: true);
    }
  }

  static Uint8List _defaultIv(int sequence) {
    final iv = Uint8List(16);
    var value = sequence < 0 ? 0 : sequence;
    for (var index = 15; index >= 12; index--) {
      iv[index] = value & 0xFF;
      value >>= 8;
    }
    return iv;
  }

  /// AES-128-CBC 解密（HLS 分片是 16 字节对齐、无 PKCS7 填充）。
  static Uint8List aes128CbcDecrypt(
    Uint8List key,
    Uint8List iv,
    Uint8List data,
  ) {
    final usable = data.length - (data.length % 16);
    if (usable <= 0) return Uint8List(0);
    final cipher = CBCBlockCipher(AESEngine())
      ..init(false, ParametersWithIV(KeyParameter(key), iv));
    final out = Uint8List(usable);
    for (var offset = 0; offset < usable; offset += 16) {
      cipher.processBlock(data, offset, out, offset);
    }
    return out;
  }

  // ── 清单解析（纯函数，单测覆盖） ─────────────────────────────

  /// 解析 m3u8 文本。[base] 是这份清单自己的地址，用于把相对路径转绝对。
  static HlsPlaylist parsePlaylist(String text, Uri base) {
    final variants = <Uri>[];
    final segments = <HlsPlaylistSegment>[];
    Uri? mapUri;
    int? mapStart;
    int? mapLength;
    var mediaSequence = 0;
    HlsPlaylistKey? currentKey;
    HlsPlaylistKey? seenKey;
    int? pendingRangeLength;
    int? pendingRangeStart;
    var lastRangeEnd = 0;
    var pendingVariantBandwidth = 0;
    var expectVariant = false;
    var pendingVariantHasResolution = false;
    final variantCandidates = <({int bandwidth, bool hasResolution, Uri uri})>[];
    var sequence = 0;

    void flushVariant(String line) {
      final uri = _resolve(line, base);
      expectVariant = false;
      if (uri == null) return;
      variantCandidates.add((
        bandwidth: pendingVariantBandwidth,
        hasResolution: pendingVariantHasResolution,
        uri: uri,
      ));
      pendingVariantBandwidth = 0;
      pendingVariantHasResolution = false;
    }

    for (final rawLine in const LineSplitter().convert(text)) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXT-X-MEDIA-SEQUENCE:')) {
        mediaSequence =
            int.tryParse(line.substring('#EXT-X-MEDIA-SEQUENCE:'.length)) ?? 0;
        sequence = mediaSequence;
        continue;
      }
      if (line.startsWith('#EXT-X-KEY:')) {
        final attrs = _parseAttributes(
          line.substring('#EXT-X-KEY:'.length),
        );
        final method = (attrs['METHOD'] ?? 'NONE').toUpperCase();
        if (method == 'NONE') {
          currentKey = null;
          seenKey = null;
          continue;
        }
        final keyUri = attrs['URI'];
        currentKey = HlsPlaylistKey(
          method: method,
          uri: keyUri == null ? null : _resolve(keyUri, base),
          iv: _parseIv(attrs['IV']),
        );
        seenKey = currentKey;
        continue;
      }
      if (line.startsWith('#EXT-X-MAP:')) {
        final attrs = _parseAttributes(
          line.substring('#EXT-X-MAP:'.length),
        );
        final uri = attrs['URI'];
        if (uri == null) continue;
        mapUri = _resolve(uri, base);
        final range = _parseByteRange(attrs['BYTERANGE'], 0);
        mapStart = range?.start;
        mapLength = range?.length;
        continue;
      }
      if (line.startsWith('#EXT-X-BYTERANGE:')) {
        final range = _parseByteRange(
          line.substring('#EXT-X-BYTERANGE:'.length),
          lastRangeEnd,
        );
        pendingRangeLength = range?.length;
        pendingRangeStart = range?.start;
        continue;
      }
      if (line.startsWith('#EXT-X-STREAM-INF:')) {
        final attrs = _parseAttributes(
          line.substring('#EXT-X-STREAM-INF:'.length),
        );
        pendingVariantBandwidth = int.tryParse(attrs['BANDWIDTH'] ?? '') ?? 0;
        pendingVariantHasResolution = attrs.containsKey('RESOLUTION');
        expectVariant = true;
        continue;
      }
      if (line.startsWith('#')) continue;
      if (expectVariant) {
        flushVariant(line);
        continue;
      }
      final uri = _resolve(line, base);
      if (uri == null) continue;
      final start = pendingRangeStart;
      final length = pendingRangeLength;
      segments.add(
        HlsPlaylistSegment(
          uri: uri,
          rangeStart: start,
          rangeLength: length,
          sequence: sequence,
          key: currentKey,
        ),
      );
      sequence++;
      if (start != null && length != null) {
        lastRangeEnd = start + length;
      } else {
        lastRangeEnd = 0;
      }
      pendingRangeStart = null;
      pendingRangeLength = null;
    }

    if (variantCandidates.isNotEmpty) {
      final sorted = [...variantCandidates]
        ..sort((a, b) => a.bandwidth.compareTo(b.bandwidth));
      // 缩略图只要 360 宽：优先挑码率最低的那一路（省流量、起得快）。
      final withResolution = sorted.where((row) => row.hasResolution);
      final picked = withResolution.isNotEmpty
          ? withResolution.first
          : sorted.first;
      variants.add(picked.uri);
    }

    return HlsPlaylist(
      variants: variants,
      segments: segments,
      mapUri: mapUri,
      mapRangeStart: mapStart,
      mapRangeLength: mapLength,
      mediaSequence: mediaSequence,
      key: seenKey,
    );
  }

  static Map<String, String> _parseAttributes(String input) {
    final result = <String, String>{};
    final pattern = RegExp('([A-Za-z0-9-]+)=("[^"]*"|[^,]*)');
    for (final match in pattern.allMatches(input)) {
      final name = match.group(1)?.toUpperCase();
      var value = match.group(2) ?? '';
      if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
        value = value.substring(1, value.length - 1);
      }
      if (name == null) continue;
      result[name] = value;
    }
    return result;
  }

  static Uint8List? _parseIv(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    var hex = raw.trim();
    if (hex.toLowerCase().startsWith('0x')) hex = hex.substring(2);
    if (hex.length % 2 != 0) hex = '0$hex';
    if (hex.length > 32) hex = hex.substring(hex.length - 32);
    final padded = hex.padLeft(32, '0');
    final out = Uint8List(16);
    for (var index = 0; index < 16; index++) {
      final byte = int.tryParse(
        padded.substring(index * 2, index * 2 + 2),
        radix: 16,
      );
      if (byte == null) return null;
      out[index] = byte;
    }
    return out;
  }

  static ({int start, int length})? _parseByteRange(
    String? raw,
    int lastEnd,
  ) {
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.trim().split('@');
    final length = int.tryParse(parts.first);
    if (length == null || length <= 0) return null;
    final start = parts.length > 1 ? int.tryParse(parts[1]) : lastEnd;
    return (start: start ?? lastEnd, length: length);
  }

  static Uri? _resolve(String raw, Uri base) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    try {
      return base.resolve(text);
    } catch (_) {
      return null;
    }
  }

  /// 解析清单（测试入口，与 [parsePlaylist] 同一个）。
  static HlsPlaylist parsePlaylistForTest(String text, Uri base) =>
      parsePlaylist(text, base);

  /// AES-128-CBC 解密（测试入口）。
  static Uint8List aes128CbcDecryptForTest(
    Uint8List key,
    Uint8List iv,
    Uint8List data,
  ) => aes128CbcDecrypt(key, iv, data);

  /// 测试/切源时释放连接池。
  static void resetForTest() {
    try {
      _client?.close(force: true);
    } catch (_) {
      // 关连接池失败无关紧要。
    }
    _client = null;
  }
}

/// 一条 m3u8 分片。
class HlsPlaylistSegment {
  const HlsPlaylistSegment({
    required this.uri,
    required this.sequence,
    this.rangeStart,
    this.rangeLength,
    this.key,
  });

  final Uri uri;
  final int sequence;
  final int? rangeStart;
  final int? rangeLength;
  final HlsPlaylistKey? key;
}

/// `#EXT-X-KEY` 解析结果。
class HlsPlaylistKey {
  const HlsPlaylistKey({required this.method, this.uri, this.iv});

  final String method;
  final Uri? uri;
  final Uint8List? iv;

  bool get isAes128 => method == 'AES-128';
}

/// 一份 m3u8 的解析结果。
class HlsPlaylist {
  const HlsPlaylist({
    required this.variants,
    required this.segments,
    required this.mediaSequence,
    this.mapUri,
    this.mapRangeStart,
    this.mapRangeLength,
    this.key,
  });

  /// 主清单里的子清单地址（按码率从低到高，缩略图取第一路）。
  final List<Uri> variants;

  /// 媒体清单里的分片。
  final List<HlsPlaylistSegment> segments;

  /// `#EXT-X-MAP`（fMP4 的 init 段）。
  final Uri? mapUri;
  final int? mapRangeStart;
  final int? mapRangeLength;

  final int mediaSequence;
  final HlsPlaylistKey? key;

  bool get isMaster => variants.isNotEmpty && segments.isEmpty;
}
