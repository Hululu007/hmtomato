import 'dart:convert';

/// 红果协议参数（field21 / flags / 版本画像）与线路（host）的当前值
/// 数据层：纯数据 + 白名单校验，无 I/O。同步服务在
/// [hongguo_route_sync.dart]，本文件只管「什么值合法、怎么合并」。
///
/// 口径（2026-12-05 用户定版「用他的线路」）：线路消费唐三果公开的
/// routes.json；协议参数走第二通道拉 N3urda 源码抠常量。两通道都
/// 只覆盖「会变的东西」，签名算法、设备身份、解析逻辑永不远程化。
/// 基线＝本包原写死值，远程/缓存的值逐项过白名单才生效，拉不到、
/// 校验不过、他停更，一律退回基线，远程永远改不坏播放。

/// 已被证实会导致新匿名会话 200/0 字节的旧 field21，命中直接忽略。
const Set<int> hongguoStaleField21 = {312};

/// 已被证实过期的旧 flags，命中直接忽略。
const Set<String> hongguoStaleFlags = {'4480000000000000'};

class HongguoWireConfig {
  const HongguoWireConfig({
    required this.field21,
    required this.flagsHex,
    required this.versionCode,
    required this.versionName,
    required this.channel,
    required this.deviceType,
    required this.deviceBrand,
    required this.osVersion,
    required this.osApi,
  });

  /// Argus/Medusa 信封字段 21 的原值（写信封时 zigzag 编码，369→738）。
  final int field21;

  /// 信封 flags，16 位 hex（小写）。
  final String flagsHex;
  final String versionCode;
  final String versionName;
  final String channel;
  final String deviceType;
  final String deviceBrand;
  final String osVersion;
  final String osApi;

  /// 包内基线＝本包原写死值（fqapp 同源基线）。注意 Medusa 信封原
  /// 写死 field21=312 正踩黑名单，基线在此修正为 369（与 Argus 的
  /// 738 zigzag 原值一致），312 永不作为可用值出现。
  static const baseline = HongguoWireConfig(
    field21: 369,
    flagsHex: '0000000000000000',
    versionCode: '74332',
    versionName: '7.4.3.32',
    channel: 'update_64',
    deviceType: '25053RT47C',
    deviceBrand: 'Redmi',
    osVersion: '16',
    osApi: '36',
  );

  List<int> get flagsBytes {
    final out = <int>[];
    for (var i = 0; i + 1 < flagsHex.length; i += 2) {
      out.add(int.parse(flagsHex.substring(i, i + 2), radix: 16));
    }
    return out;
  }

  HongguoWireConfig copyWith({
    int? field21,
    String? flagsHex,
    String? versionCode,
    String? versionName,
    String? channel,
    String? deviceType,
    String? deviceBrand,
    String? osVersion,
    String? osApi,
  }) {
    return HongguoWireConfig(
      field21: field21 ?? this.field21,
      flagsHex: flagsHex ?? this.flagsHex,
      versionCode: versionCode ?? this.versionCode,
      versionName: versionName ?? this.versionName,
      channel: channel ?? this.channel,
      deviceType: deviceType ?? this.deviceType,
      deviceBrand: deviceBrand ?? this.deviceBrand,
      osVersion: osVersion ?? this.osVersion,
      osApi: osApi ?? this.osApi,
    );
  }

  static bool validField21(int v) =>
      v >= 200 && v <= 500 && !hongguoStaleField21.contains(v);

  static bool validFlags(String v) =>
      RegExp(r'^[0-9a-fA-F]{16}$').hasMatch(v) &&
      !hongguoStaleFlags.contains(v.toLowerCase());

  static bool validVersionCode(String v) =>
      RegExp(r'^[0-9]{5}$').hasMatch(v) &&
      int.parse(v) >= 74000 &&
      int.parse(v) <= 79999;

  /// 只接受当前系列（7.4+）的画像；旧模块的 7.1.x 不能覆盖现行协议。
  static bool validVersionName(String v) {
    if (!RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$').hasMatch(v)) {
      return false;
    }
    final parts = v.split('.');
    final major = int.tryParse(parts[0]);
    final minor = int.tryParse(parts[1]);
    return major == 7 && minor != null && minor >= 4;
  }

  static bool validChannel(String v) =>
      RegExp(r'^[A-Za-z0-9_\-]{2,32}$').hasMatch(v);

  static bool validDeviceType(String v) =>
      RegExp(r'^[A-Za-z0-9_\-]{3,32}$').hasMatch(v);

  static bool validDeviceBrand(String v) =>
      RegExp(r'^[A-Za-z0-9_\-]{2,24}$').hasMatch(v);

  static bool validOsVersion(String v) => RegExp(r'^[0-9]{1,2}$').hasMatch(v);

  static bool validOsApi(String v) => RegExp(r'^[0-9]{2}$').hasMatch(v);

  /// 全量复验：缓存回读与远程应用共用，任一项不合格整份不认。
  bool get isValid =>
      validField21(field21) &&
      validFlags(flagsHex) &&
      validVersionCode(versionCode) &&
      validVersionName(versionName) &&
      validChannel(channel) &&
      validDeviceType(deviceType) &&
      validDeviceBrand(deviceBrand) &&
      validOsVersion(osVersion) &&
      validOsApi(osApi);

  /// 从 N3urda 源码文本（V5Constants / VendorConstants / Signer 三份
  /// 拼接）逐项抠常量：每一项独立过白名单，过一项应用一项，不合规
  /// 只丢那一项。返回应用后的配置、是否有变化、以及有几项过了白名单
  /// （validSeen=0 表示远程源整体过旧/不合规、无可应用项，与「远程
  /// 与当前一致」是两回事，状态面要分开报）。
  ({HongguoWireConfig config, bool changed, int validSeen}) updateFromSources(
    List<String> sources,
  ) {
    final text = sources.join('\n');
    var next = this;
    var changed = false;
    var validSeen = 0;

    final field21Match =
        RegExp(r'const\s+val\s+field21\s*=\s*(\d{1,4})').firstMatch(text);
    if (field21Match != null) {
      final value = int.tryParse(field21Match.group(1)!);
      if (value != null && validField21(value)) {
        validSeen++;
        if (value != next.field21) {
          next = next.copyWith(field21: value);
          changed = true;
        }
      }
    }

    final flagsMatch = RegExp(
      r'val\s+flags\s*=\s*(ByteArray\s*\(\s*8\s*\)|hex\s*\(\s*"([0-9a-fA-F]{16})"\s*\))',
    ).firstMatch(text);
    if (flagsMatch != null) {
      final raw = flagsMatch.group(1)!;
      final value = raw.startsWith('ByteArray')
          ? '0000000000000000'
          : flagsMatch.group(2)!.toLowerCase();
      if (validFlags(value)) {
        validSeen++;
        if (value != next.flagsHex) {
          next = next.copyWith(flagsHex: value);
          changed = true;
        }
      }
    }

    String? pair(String key) =>
        RegExp('"$key"\\s*to\\s*"([^"]*)"').firstMatch(text)?.group(1);

    void apply(String? value, bool Function(String) valid,
        HongguoWireConfig Function(HongguoWireConfig, String) set) {
      if (value == null || !valid(value)) return;
      validSeen++;
      final updated = set(next, value);
      if (updated != next) {
        next = updated;
        changed = true;
      }
    }

    apply(pair('version_code'), validVersionCode,
        (c, v) => c.versionCode == v ? c : c.copyWith(versionCode: v));
    apply(pair('version_name'), validVersionName,
        (c, v) => c.versionName == v ? c : c.copyWith(versionName: v));
    apply(pair('channel'), validChannel,
        (c, v) => c.channel == v ? c : c.copyWith(channel: v));
    apply(pair('device_type'), validDeviceType,
        (c, v) => c.deviceType == v ? c : c.copyWith(deviceType: v));
    apply(pair('device_brand'), validDeviceBrand,
        (c, v) => c.deviceBrand == v ? c : c.copyWith(deviceBrand: v));
    apply(pair('os_version'), validOsVersion,
        (c, v) => c.osVersion == v ? c : c.copyWith(osVersion: v));
    apply(pair('os_api'), validOsApi,
        (c, v) => c.osApi == v ? c : c.copyWith(osApi: v));

    return (config: next, changed: changed, validSeen: validSeen);
  }

  String encode() => jsonEncode({
        'field21': field21,
        'flagsHex': flagsHex,
        'versionCode': versionCode,
        'versionName': versionName,
        'channel': channel,
        'deviceType': deviceType,
        'deviceBrand': deviceBrand,
        'osVersion': osVersion,
        'osApi': osApi,
      });

  /// 缓存回读：黑名单单项（field21/flags）先回基线值，其余逐项全量
  /// 复验，任一项越界或缺失整份作废（返回 null，调用方回基线）。
  static HongguoWireConfig? tryRestore(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    final map = decoded;
    final rawField21 = map['field21'];
    final rawFlags = map['flagsHex'];
    String str(String key) => map[key] is String ? map[key] as String : '';
    final candidate = HongguoWireConfig(
      field21: rawField21 is int && !hongguoStaleField21.contains(rawField21)
          ? rawField21
          : baseline.field21,
      flagsHex: rawFlags is String &&
              !hongguoStaleFlags.contains(rawFlags.toLowerCase())
          ? rawFlags.toLowerCase()
          : baseline.flagsHex,
      versionCode: str('versionCode'),
      versionName: str('versionName'),
      channel: str('channel'),
      deviceType: str('deviceType'),
      deviceBrand: str('deviceBrand'),
      osVersion: str('osVersion'),
      osApi: str('osApi'),
    );
    return candidate.isValid ? candidate : null;
  }

  @override
  bool operator ==(Object other) =>
      other is HongguoWireConfig &&
      other.field21 == field21 &&
      other.flagsHex == flagsHex &&
      other.versionCode == versionCode &&
      other.versionName == versionName &&
      other.channel == channel &&
      other.deviceType == deviceType &&
      other.deviceBrand == deviceBrand &&
      other.osVersion == osVersion &&
      other.osApi == osApi;

  @override
  int get hashCode => Object.hash(field21, flagsHex, versionCode, versionName,
      channel, deviceType, deviceBrand, osVersion, osApi);
}

/// 进程内当前协议参数：同步服务换上，签名栈与取流链读取。
class HongguoWire {
  static HongguoWireConfig current = HongguoWireConfig.baseline;

  static void reset() => current = HongguoWireConfig.baseline;
}

/// 一条取源线路（host + path）。path 在本壳 Dart 链只作文件真伪
/// 校验（主播放 POST 路径写死在各客户端，不随线路同步）。
class HongguoRoute {
  const HongguoRoute({required this.id, required this.host, required this.path});

  final String id;
  final String host;
  final String path;

  Map<String, String> toJson() => {'id': id, 'host': host, 'path': path};

  @override
  bool operator ==(Object other) =>
      other is HongguoRoute && other.host == host && other.path == path;

  @override
  int get hashCode => Object.hash(host, path);

  @override
  String toString() => 'HongguoRoute($id, $host, $path)';
}

const String hongguoBaselineHostA = 'api5-normal-sinfonlinea.fqnovel.com';
const String hongguoBaselineHostB = 'api5-normal-sinfonlineb.fqnovel.com';
const String hongguoBaselinePath = '/reading/bookapi/video_tab/video_model/v1/';

/// 内置基线线路：远程永远删不掉，合并时恒补回。
const List<HongguoRoute> hongguoBaselineRoutes = [
  HongguoRoute(id: 'a', host: hongguoBaselineHostA, path: hongguoBaselinePath),
  HongguoRoute(id: 'b', host: hongguoBaselineHostB, path: hongguoBaselinePath),
];

/// 线路真伪校验：host 必须是 fqnovel 域名，path 必须是对的端点。
bool isValidHongguoRoute(String host, String path) =>
    host.endsWith('.fqnovel.com') && path.contains('video_tab/video_model');

/// 解析 routes.json 本体，兼容四种形态：`{"routes":[…]}`、
/// `{"data":{"routes":[…]}}`、裸数组、纯文本（含端点 URL 的文本）。
/// 只收过真伪校验的条目；一条都不过返回空表。
List<HongguoRoute> parseHongguoRoutes(String body) {
  final out = <HongguoRoute>[];
  void addEntry(Object? entry) {
    if (entry is! Map) return;
    final host = entry['host']?.toString() ?? '';
    final path = entry['path']?.toString() ?? '';
    if (!isValidHongguoRoute(host, path)) return;
    out.add(HongguoRoute(
      id: entry['id']?.toString() ?? '',
      host: host,
      path: path,
    ));
  }

  Object? decoded;
  try {
    decoded = jsonDecode(body);
  } catch (_) {
    decoded = null;
  }
  if (decoded is Map) {
    final routes = decoded['routes'];
    if (routes is List) routes.forEach(addEntry);
    final data = decoded['data'];
    if (data is Map && data['routes'] is List) {
      (data['routes'] as List).forEach(addEntry);
    }
  } else if (decoded is List) {
    decoded.forEach(addEntry);
  }
  if (out.isEmpty) {
    // 纯文本兜底：从任意文本里抠端点 URL。
    final pattern = RegExp(
      r'https://([A-Za-z0-9.\-]+)(/reading/bookapi/video_tab/video_model[^"'
      r"'\s]*)",
    );
    for (final match in pattern.allMatches(body)) {
      final host = match.group(1)!;
      final path = match.group(2)!;
      if (isValidHongguoRoute(host, path)) {
        out.add(HongguoRoute(id: '', host: host, path: path));
      }
    }
  }
  // 去重（host+path）。
  final seen = <String>{};
  out.retainWhere((r) => seen.add('${r.host}${r.path}'));
  return out;
}

/// 合并：远程在前、内置基线恒补回、去重、上限 8 条。
///
/// 我方基线名额预留（2026-12-05 用户令「我们自己的线路要保留」）：
/// 远程最多占 (8 − 基线条数) 条，基线 A/B 恒占表尾——远程给再多
/// 线路也挤不掉我方原有线路，任何一条不许因接入他的 routes 消失；
/// 远程与基线同名（同 host+path）时不顶替，表里恒是基线条目本体。
List<HongguoRoute> mergeHongguoRoutes(List<HongguoRoute> remote) {
  final merged = <HongguoRoute>[];
  // 基线键预占位（同名不顶替）：远程与基线同 host+path 的条目直接
  // 跳过且不占远程配额——表里那一条恒是我方基线条目本体（id 恒
  // a/b），远程只许新增基线之外的线路，不许以同名副本顶替自有。
  final seen = <String>{
    for (final route in hongguoBaselineRoutes) '${route.host}${route.path}',
  };
  final remoteQuota = 8 - hongguoBaselineRoutes.length;
  var remoteTaken = 0;
  for (final route in remote) {
    if (remoteTaken >= remoteQuota) break;
    if (!isValidHongguoRoute(route.host, route.path)) continue;
    if (seen.add('${route.host}${route.path}')) {
      merged.add(route);
      remoteTaken++;
    }
  }
  merged.addAll(hongguoBaselineRoutes);
  return merged;
}

String encodeHongguoRoutes(List<HongguoRoute> routes) => jsonEncode({
      'routes': [for (final r in routes) r.toJson()],
    });

/// 进程内当前线路表：同步服务换上，取流链/账号线读取。
class HongguoRoutes {
  static List<HongguoRoute> current = hongguoBaselineRoutes;

  static void reset() => current = hongguoBaselineRoutes;
}

List<String> _hostsInOrder(List<HongguoRoute> routes, String preferred) {
  final hosts = <String>[];
  for (final route in routes) {
    if (!hosts.contains(route.host)) hosts.add(route.host);
  }
  hosts.sort((a, b) {
    if (a == preferred) return -1;
    if (b == preferred) return 1;
    return 0;
  });
  return hosts;
}

/// 内容链（hgtv）域名候选：B 优先。
List<String> hongguoContentHosts([List<HongguoRoute>? routes]) =>
    _hostsInOrder(routes ?? HongguoRoutes.current, hongguoBaselineHostB);

/// 账号线域名：A 优先。
String hongguoAccountHost([List<HongguoRoute>? routes]) =>
    _hostsInOrder(routes ?? HongguoRoutes.current, hongguoBaselineHostA).first;

/// 按协议参数改写 UA 的版本段/系统段；档案池身份再改机型段（真机
/// 身份的机型段是真机自己的，不动）。
String hongguoWireUserAgent(
  String userAgent,
  HongguoWireConfig wire, {
  required bool poolDevice,
}) {
  var out = userAgent.replaceFirst(
    RegExp(r'com\.phoenix\.read/\d+'),
    'com.phoenix.read/${wire.versionCode}',
  );
  out = out.replaceFirst(
    RegExp(r'Android [^;]+'),
    'Android ${wire.osVersion}',
  );
  if (poolDevice) {
    out = out.replaceFirst(
      RegExp(r'; [^;]+; Build/'),
      '; ${wire.deviceType}; Build/',
    );
  }
  return out;
}
