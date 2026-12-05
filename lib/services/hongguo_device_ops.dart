/// 红果设备身份的运维面（运维三件批件一）：把
/// [HongguoIdentityService] 的身份生命周期开放给用户——
///
/// - **钉死复用**：身份建立后落盘钉死，同一身份一直复用；本服务
///   不新增任何自动换号路径，换身份只有既有三种自动触发（跨天 /
///   换网络 / 被服务端拒）与下面这件用户手动重置。
/// - **一键重置**：纪元 +1 换根（见 hongguo_identity 的 resetEpoch）
///   ＋清身份落盘＋清播放预取缓存（取流解析缓存与兜底匹配缓存）。
///   匿名链是无状态请求（package:http 不落 Cookie 罐），没有单独
///   的 Cookie 存储可清；账号登录、收藏、观看历史一律不动。下次
///   打开红果内容时按新纪元建立一套新身份，只建立一次。
/// - **真实链检测**：不用旁路探活接口，走与正片完全相同的一条
///   链（目录 → 详情 → 取流）逐部试到第一部能拿到可播地址为止，
///   结论是中文一句话（「正常 · {剧名} 可播（720P）」形态）。
library;

import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'drama_playback.dart';
import 'drama_site_content.dart';
import 'episode_source_cache.dart';
import 'hgtv_content.dart';
import 'hongguo_fallback.dart';
import 'hongguo_identity.dart';

/// 一次真实链检测的结论。
class HongguoHealthResult {
  const HongguoHealthResult({
    required this.ok,
    required this.headline,
    required this.detail,
    required this.atMs,
  });

  final bool ok;

  /// 状态行一句话：成功「正常 · {剧名} 可播（720P）」；
  /// 失败「异常 · 未能取到可播线路」。
  final String headline;

  /// 补充说明（试了几部、卡在哪一步）。
  final String detail;

  /// 检测完成时间（毫秒戳）。
  final int atMs;

  Map<String, dynamic> toJson() => {
    'ok': ok,
    'headline': headline,
    'detail': detail,
    'atMs': atMs,
  };

  factory HongguoHealthResult.fromJson(Map<String, dynamic> json) {
    return HongguoHealthResult(
      ok: json['ok'] == true,
      headline: '${json['headline'] ?? ''}',
      detail: '${json['detail'] ?? ''}',
      atMs: json['atMs'] is num ? (json['atMs'] as num).toInt() : 0,
    );
  }
}

/// 真实链检测的样本来源：生产用红果 App 链客户端；测试注入假的。
typedef HongguoProbeClientFactory = DramaSiteContentClient Function();

/// 走正片链逐部试播：目录首页取前 [sampleCount] 部，逐部
/// 详情 → 第一集 → 取流，拿到非空可播地址即算通。总预算
/// [budget]（默认 20 秒，与唐三果检测同量级），超时按失败收尾。
Future<HongguoHealthResult> probeHongguoPlayback({
  required HongguoProbeClientFactory clientFactory,
  int sampleCount = 6,
  Duration budget = const Duration(seconds: 20),
  DateTime Function()? clock,
}) async {
  final now = clock ?? DateTime.now;
  HongguoHealthResult finish(bool ok, String headline, String detail) {
    return HongguoHealthResult(
      ok: ok,
      headline: headline,
      detail: detail,
      atMs: now().millisecondsSinceEpoch,
    );
  }

  final client = clientFactory();
  final deadline = now().add(budget);
  Duration remaining() {
    final left = deadline.difference(now());
    return left.isNegative ? Duration.zero : left;
  }

  List<DramaSiteItem> items;
  try {
    final page = await client
        .catalog('home', 1)
        .timeout(remaining());
    items = page.items.take(sampleCount).toList();
  } catch (error) {
    return finish(false, '异常 · 目录拉取失败', '红果目录暂时不可用，请稍后重试');
  }
  if (items.isEmpty) {
    return finish(false, '异常 · 目录为空', '红果目录没有返回任何剧目');
  }
  var tried = 0;
  var lastStage = '详情';
  for (final item in items) {
    if (remaining() <= Duration.zero) break;
    tried++;
    try {
      lastStage = '详情';
      final detail = await client.detail(item.id).timeout(remaining());
      if (detail.episodes.isEmpty) continue;
      lastStage = '取流';
      final source = await client
          .playSource(detail.episodes.first)
          .timeout(remaining());
      if (source.url.trim().isEmpty) continue;
      final quality = hongguoQualityLabel(source);
      final headline = quality.isEmpty
          ? '正常 · ${item.title} 可播'
          : '正常 · ${item.title} 可播（$quality）';
      return finish(true, headline, '经真实播放链验证：第 $tried 部样本取流成功');
    } catch (_) {
      // 换下一部样本继续试，全部试完才算失败。
      continue;
    }
  }
  return finish(
    false,
    '异常 · 未能取到可播线路',
    '共试 $tried 部样本，最后卡在「$lastStage」一步；'
        '若整台设备或当前网络已被上游限流，单独重置身份可能仍为空，'
        '需要同时更换网络或设备指纹',
  );
}

/// 取流结果的清晰度标签：优先变体高度（720 → 「720P」），没有
/// 高度时用变体名里的数字段，再没有就空（结论不写清晰度）。
String hongguoQualityLabel(DramaPlaySource source) {
  var best = 0;
  for (final variant in source.variants) {
    if (variant.height > best) best = variant.height;
  }
  if (best > 0) return '${best}P';
  for (final variant in source.variants) {
    final match = RegExp(r'(\d{3,4})\s*[pP]').firstMatch(variant.name);
    if (match != null) return '${match.group(1)}P';
  }
  return '';
}

/// 设备身份运维服务：重置编排 + 检测状态落盘回显。
class HongguoDeviceOpsService {
  HongguoDeviceOpsService({
    HongguoIdentityService? identityService,
    HongguoProbeClientFactory? clientFactory,
    Future<HongguoHealthResult> Function()? healthProbe,
  }) : _identityService = identityService ?? HongguoIdentityService.shared,
       _clientFactory = clientFactory ?? (() => HgtvContentClient()),
       _probe = healthProbe;

  static final HongguoDeviceOpsService shared = HongguoDeviceOpsService();

  static const _healthKey = 'hongguo_device_health_v1';
  static const _resetNoteKey = 'hongguo_device_reset_note_v1';

  final HongguoIdentityService _identityService;
  final HongguoProbeClientFactory _clientFactory;
  final Future<HongguoHealthResult> Function()? _probe;

  /// 当前定格身份（同步快照；还没建立过时是临时派生，页面文案
  /// 按「下次打开红果时正式建立」理解，不冒充已注册）。
  HongguoAnonIdentity currentIdentity() => _identityService.snapshot();

  int get resetEpoch => _identityService.resetEpoch;

  /// 一键重置：换根 + 清缓存 + 清检测状态 + 落一条重置注记。
  /// 返回给页面展示的一句话。
  Future<String> resetDeviceIdentity() async {
    await _identityService.resetIdentity();
    // 预取缓存：取流解析缓存（逐出全部）与兜底链的剧目匹配缓存。
    DramaPlaySourceCache.instance.clear();
    HongguoFallback.clearSeriesCache();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_healthKey);
      await prefs.setString(
        _resetNoteKey,
        '设备身份已重置，等待下次播放重新建立',
      );
    } catch (_) {
      // 注记落盘失败不挡重置本身。
    }
    return '设备身份已重置，等待下次播放重新建立';
  }

  /// 上次重置留下的注记（页面回显；没有为空）。
  Future<String> resetNote() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_resetNoteKey) ?? '';
    } catch (_) {
      return '';
    }
  }

  /// 跑一次真实链检测并落盘结果。
  Future<HongguoHealthResult> runHealthCheck() async {
    final probe = _probe;
    final result = probe != null
        ? await probe()
        : await probeHongguoPlayback(clientFactory: _clientFactory);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_healthKey, jsonEncode(result.toJson()));
      // 有了新鲜检测结论，重置注记就过时了。
      await prefs.remove(_resetNoteKey);
    } catch (_) {
      // 结果落盘失败不挡本次展示。
    }
    return result;
  }

  /// 上次检测结果（页面回显；没检测过为 null）。
  Future<HongguoHealthResult?> lastHealth() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_healthKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      return HongguoHealthResult.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }
}
