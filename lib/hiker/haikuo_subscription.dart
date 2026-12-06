import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'haikuo_codec.dart';
import 'haikuo_program.dart';
import 'haikuo_store.dart';

/// 海阔规则版本号比较：抽数字段逐段比（`v16` 与 `16` 同值、
/// `2026.12.30` 按段比大小、空版本最小）。订阅源的 version
/// 在野形态不一（整数、v 前缀、日期串都有），只认数字段是
/// 唯一能通吃的口径；数字段全同即同版。
int compareHaikuoVersions(String a, String b) {
  List<int> parts(String v) => [
    for (final match in RegExp(r'\d+').allMatches(v))
      int.tryParse(match.group(0)!) ?? 0,
  ];
  final pa = parts(a);
  final pb = parts(b);
  final n = math.max(pa.length, pb.length);
  for (var i = 0; i < n; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x < y ? -1 : 1;
  }
  return 0;
}

/// 把一条已入库规则导成「订阅单元」：整条规则 JSON ＋ version
/// 字段（对位原版订阅形态 subscription-*.json：整条规则即
/// 订阅单元，version 是更新判据）。规则原文里已有 version 的
/// 以条目登记的版本为准重写；版本是纯数字时写数字（与原版
/// 样例一致），其余写字符串。分享出去的单元被对方放到一个
/// 地址上，就是一份可订阅的源。
String buildSubscriptionUnitJson(HaikuoProgram program) {
  Map<String, dynamic>? map;
  final raw = program.rawJson.trim();
  if (raw.startsWith('{')) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        map = {for (final e in decoded.entries) '${e.key}': e.value};
      }
    } catch (_) {
      // 原文解不开就走下面的最小组装
    }
  }
  map ??= <String, dynamic>{
    'title': program.name,
    if (program.url.isNotEmpty) 'url': program.url,
    if (program.script.isNotEmpty) 'find_rule': program.script,
  };
  map['title'] = program.name;
  final versionText = program.version.trim();
  final numeric = int.tryParse(versionText);
  map['version'] = numeric ?? (versionText.isEmpty ? 1 : versionText);
  return const JsonEncoder.withIndent('  ').convert(map);
}

/// 一条订阅登记：哪条规则、订的哪个地址、上次已知的版本。
class HaikuoSubscription {
  const HaikuoSubscription({
    required this.programId,
    required this.name,
    required this.sourceUrl,
    required this.version,
    this.updatedAt,
  });

  final String programId;
  final String name;
  final String sourceUrl;

  /// 本地已知的最新版本（登记时/上次更新成功后的版本）。
  final String version;
  final DateTime? updatedAt;

  Map<String, dynamic> toJson() => {
    'programId': programId,
    'name': name,
    'sourceUrl': sourceUrl,
    'version': version,
    'updatedAt': (updatedAt ?? DateTime.now()).toIso8601String(),
  };

  static HaikuoSubscription fromJson(Map<String, dynamic> json) {
    return HaikuoSubscription(
      programId: '${json['programId'] ?? ''}',
      name: '${json['name'] ?? ''}',
      sourceUrl: '${json['sourceUrl'] ?? ''}',
      version: '${json['version'] ?? ''}',
      updatedAt: DateTime.tryParse('${json['updatedAt'] ?? ''}'),
    );
  }

  HaikuoSubscription copyWith({
    String? programId,
    String? name,
    String? version,
    DateTime? updatedAt,
  }) {
    return HaikuoSubscription(
      programId: programId ?? this.programId,
      name: name ?? this.name,
      sourceUrl: sourceUrl,
      version: version ?? this.version,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// 一次检查更新的结果：订阅源拉回来了、同名规则找到了才有
/// [remote]；[error] 非空表示这条没查成（原因中文写清）。
class HaikuoSubscriptionCheck {
  const HaikuoSubscriptionCheck({
    required this.subscription,
    this.remote,
    this.error = '',
  });

  final HaikuoSubscription subscription;
  final HaikuoProgram? remote;
  final String error;

  String get remoteVersion => remote?.version ?? '';

  bool get hasUpdate =>
      remote != null &&
      compareHaikuoVersions(remoteVersion, subscription.version) > 0;
}

/// 订阅登记与更新：登记表落海阔仓库根目录的
/// subscriptions.json（与 programs.json 并列）；检查更新是
/// 手动触发（面板点按），不做后台轮询。更新走仓库 addAll 的
/// 同名原位替换，登记里的版本随之推进。
class HaikuoSubscriptionStore {
  HaikuoSubscriptionStore({required this.haikuoStore, this.httpClient});

  final HaikuoStore haikuoStore;

  /// 可注入的 HTTP 客户端（测试用 MockClient）；不传时每次
  /// 检查新建、用完关。
  final http.Client? httpClient;

  static const _fileName = 'subscriptions.json';

  Future<File> get _file async {
    final dir = await haikuoStore.root;
    return File(p.join(dir.path, _fileName));
  }

  Future<List<HaikuoSubscription>> list() async {
    try {
      final file = await _file;
      if (!await file.exists()) return const [];
      final decoded = jsonDecode(await file.readAsString());
      final list = decoded is Map ? decoded['subscriptions'] : decoded;
      if (list is! List) return const [];
      return [
        for (final item in list)
          if (item is Map)
            HaikuoSubscription.fromJson({
              for (final e in item.entries) '${e.key}': e.value,
            }),
      ];
    } catch (_) {
      // 登记文件坏了当空表：不拖垮面板，下一次登记会重写。
      return const [];
    }
  }

  Future<void> _writeAll(List<HaikuoSubscription> subs) async {
    final file = await _file;
    final payload = {
      'version': 1,
      'subscriptions': subs.map((s) => s.toJson()).toList(),
    };
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(payload), flush: true);
    await temp.rename(file.path);
  }

  /// 登记/刷新一条订阅（同 programId 覆盖旧登记）。
  Future<void> register({
    required HaikuoProgram program,
    required String sourceUrl,
  }) async {
    final subs = await list();
    final entry = HaikuoSubscription(
      programId: program.id,
      name: program.name,
      sourceUrl: sourceUrl,
      version: program.version,
      updatedAt: DateTime.now(),
    );
    final next = [
      for (final sub in subs)
        if (sub.programId != program.id) sub,
      entry,
    ];
    await _writeAll(next);
  }

  Future<void> remove(String programId) async {
    final subs = await list();
    await _writeAll([
      for (final sub in subs)
        if (sub.programId != programId) sub,
    ]);
  }

  /// 检查一条订阅：拉源 → 解析 → 按名找同名规则 → 比版本。
  /// 任何失败收成 [HaikuoSubscriptionCheck.error]（中文），不抛。
  Future<HaikuoSubscriptionCheck> check(HaikuoSubscription sub) async {
    try {
      final bytes = await _fetch(sub.sourceUrl);
      final programs = HaikuoCodec.parseBytes(bytes, origin: '订阅源');
      for (final program in programs) {
        if (program.name == sub.name) {
          return HaikuoSubscriptionCheck(subscription: sub, remote: program);
        }
      }
      return HaikuoSubscriptionCheck(
        subscription: sub,
        error: '订阅源里没找到同名规则「${sub.name}」',
      );
    } on HaikuoFormatException catch (e) {
      return HaikuoSubscriptionCheck(subscription: sub, error: e.message);
    } catch (_) {
      return HaikuoSubscriptionCheck(
        subscription: sub,
        error: '检查更新失败：订阅源解析不了',
      );
    }
  }

  /// 应用一次更新：远程规则经仓库同名原位替换入库，登记的
  /// 版本与 programId 随入库结果推进（替换时 id 不变、按名
  /// 兜底也认）。返回仓库的导入结果供呈现层汇总。
  Future<HaikuoImportResult> applyUpdate(HaikuoSubscriptionCheck check) async {
    final remote = check.remote;
    if (remote == null) {
      throw const HaikuoFormatException('没有可应用的更新');
    }
    final result = await haikuoStore.addAll([remote], origin: '订阅更新');
    final landed = [...result.added, ...result.updated];
    if (landed.isNotEmpty) {
      final subs = await list();
      await _writeAll([
        for (final sub in subs)
          if (sub.programId == check.subscription.programId)
            sub.copyWith(
              programId: landed.first.id,
              name: landed.first.name,
              version: remote.version,
              updatedAt: DateTime.now(),
            )
          else
            sub,
      ]);
    }
    return result;
  }

  Future<List<int>> _fetch(String url) async {
    final client = httpClient ?? http.Client();
    try {
      final response = await client
          .get(
            Uri.parse(url),
            headers: const {
              'User-Agent':
                  'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
                  '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36',
              'Accept': 'application/json, text/plain, */*',
            },
          )
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw HaikuoFormatException('检查更新失败：HTTP ${response.statusCode}');
      }
      return response.bodyBytes;
    } on HaikuoFormatException {
      rethrow;
    } catch (_) {
      throw const HaikuoFormatException('检查更新失败：连不上订阅源');
    } finally {
      if (httpClient == null) client.close();
    }
  }
}
