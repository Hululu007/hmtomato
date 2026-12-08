import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'js_spider_package.dart';
import 'source_registry.dart';

/// 取一个接口文件（可注入，单测不联网）。
typedef JsInterfaceFetcher = Future<Uint8List?> Function(String url);

const _interfaceUserAgent =
    'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0 Mobile Safari/537.36';

/// 默认取文件：http GET，非 200 或空包都当失败（返回 null 由调用方报中文错）。
Future<Uint8List?> httpJsInterfaceFetcher(String url) async {
  try {
    final response = await http
        .get(Uri.parse(url), headers: const {'User-Agent': _interfaceUserAgent})
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      return null;
    }
    return response.bodyBytes;
  } catch (_) {
    return null;
  }
}

/// 一个 js 接口安装完之后的结果。
class JsInterfaceInstallResult {
  const JsInterfaceInstallResult({
    required this.entries,
    required this.summary,
    this.warnings = const [],
  });

  final List<SourceEntry> entries;

  /// 一行给人看的结论（形态、站数、校验结果）。
  final String summary;

  final List<String> warnings;

  bool get ok => entries.isNotEmpty;
}

/// 按「接口地址」装一个 CatVod / 猫影视 js 接口。
///
/// 支持用户实际会贴的四种：
/// - `…/index.js.md5`（彩豆猫源那种）→ 取同名 `.js` 并校验 md5；
/// - `…/index.js` → 直接取，同目录 `.md5` 有就一并校验；
/// - 目录或裸域名 → 补 `index.js` + `index.js.md5`；
/// - `…/xxx.zip` → 从包里取 `index.js`（同包 `.md5` 有就校验）。
///
/// 一个文件里打多个站（路由型接口常见）时，按 `meta.key` 逐站注册，
/// 名字取 `meta.name`，站名不重复加后缀。
Future<JsInterfaceInstallResult> installJsInterface({
  required SourceRegistry registry,
  required String rawUrl,
  ContentType contentType = ContentType.video,
  JsInterfaceFetcher fetch = httpJsInterfaceFetcher,
}) async {
  final target = resolveJsInterfaceTarget(rawUrl);
  if (target.kind == JsInterfaceTargetKind.tvboxConfig) {
    throw const FormatException(
      '这是 TVBox 的 config.json，不是 js 接口；请把它当「远程 JSON 配置」导入',
    );
  }

  final warnings = <String>[];
  String source;
  String? expectedMd5;
  String jsUrl = target.jsUrl;

  if (target.kind == JsInterfaceTargetKind.archive) {
    final bytes = await fetch(target.jsUrl);
    if (bytes == null) {
      throw const FormatException('压缩包下载失败，检查一下地址能不能直接打开');
    }
    final archive = extractJsInterfaceFromArchive(bytes);
    source = archive.js;
    jsUrl = '${target.jsUrl}#${archive.jsName}';
    expectedMd5 = archive.md5HexValue;
    if (archive.configJs.isNotEmpty) {
      warnings.add('包里带 ${archive.configName}（界面主题配置），本壳不套用');
    }
  } else {
    if (target.md5Url.isNotEmpty) {
      final md5Bytes = await fetch(target.md5Url);
      if (md5Bytes == null) {
        warnings.add('没取到 .md5 校验文件，跳过校验');
      } else {
        expectedMd5 = parseMd5File(
          utf8.decode(md5Bytes, allowMalformed: true),
        );
        if (expectedMd5 == null) {
          warnings.add('.md5 文件内容不是 32 位摘要，跳过校验');
        }
      }
    }
    final jsBytes = await fetch(jsUrl);
    if (jsBytes == null) {
      throw const FormatException('接口文件下载失败，检查一下地址能不能直接打开');
    }
    final check = verifyJsMd5(jsBytes, expectedMd5);
    if (!check.ok) {
      throw FormatException(check.failureText);
    }
    source = utf8.decode(jsBytes, allowMalformed: true);
  }

  if (source.trim().isEmpty) {
    throw const FormatException('接口文件是空的');
  }

  final analyzed = analyzeJsSpider(source);
  final sites = analyzed.sites;
  final summaryBits = <String>[
    analyzed.formLabel,
    if (sites.length > 1) '${sites.length} 个站',
    if (expectedMd5 != null) 'md5 已校验',
  ];
  if (analyzed.runtimeNote.isNotEmpty) {
    warnings.add(analyzed.runtimeNote);
  }
  if (analyzed.form == JsSpiderForm.websiteBundle) {
    warnings.add('这份文件是网页应用包，不是接口，装上也不会出分类列表');
  }

  final entries = <SourceEntry>[];
  if (analyzed.form == JsSpiderForm.catvodServer && sites.isNotEmpty) {
    for (final site in sites) {
      final entry = await registry.addJsImport(
        site.name,
        source,
        contentType: contentType,
        siteKey: site.key,
        form: analyzed.form,
        interfaceUrl: rawUrl.trim(),
        md5: expectedMd5 ?? '',
      );
      entries.add(entry);
    }
  } else {
    final fallbackName = sites.isNotEmpty
        ? sites.first.name
        : _nameFromUrl(target.jsUrl);
    final entry = await registry.addJsImport(
      fallbackName,
      source,
      contentType: contentType,
      siteKey: sites.isNotEmpty ? sites.first.key : '',
      form: analyzed.form,
      interfaceUrl: rawUrl.trim(),
      md5: expectedMd5 ?? '',
    );
    entries.add(entry);
  }

  return JsInterfaceInstallResult(
    entries: entries,
    summary: summaryBits.join(' · '),
    warnings: warnings,
  );
}

/// 从地址里取个像样的默认站名：`.../cat/index.js` → `cat`。
String _nameFromUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return 'js 接口';
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segments.length >= 2) {
    final dir = segments[segments.length - 2];
    if (dir.isNotEmpty && dir != 'main' && dir != 'master') return dir;
  }
  final host = uri.host.split('.').first;
  return host.isEmpty ? 'js 接口' : host;
}

/// 判一段源码是不是「一个文件打多个站」的路由型接口（UI 预览用）。
List<JsSpiderSite> previewJsInterfaceSites(String source) =>
    extractJsSpiderSites(source);
