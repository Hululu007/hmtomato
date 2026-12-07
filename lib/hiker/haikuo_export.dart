import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart' as share_plus;

import 'haikuo_helpers.dart';
import 'haikuo_program.dart';

/// 海阔规则的分享与导出（2026-12-07 用户令：要官方 App 那种分享和导出）。
///
/// 官方那套是三条路，这里一一对上：
/// 1. **分享口令**：`海阔视界规则分享，当前分享的是：小程序￥home_rule￥<base64>￥`
///    —— 由 [HaikuoCodec.buildShareCode] 生成，复制 + 系统分享面板；
/// 2. **导出单条规则**：写成一个 `.json` 文件（规则原始 JSON，原样不改），
///    再调系统分享面板把文件发出去（微信/QQ/文件管理器都收）；
/// 3. **导出多条**：打成 `.zip`，里面一条规则一个 `.json`，换机/备份一次带走。
///
/// 写文件一律落在应用文档目录的 `haikuo_exports/` 下，不碰用户其它目录；
/// 分享调不起（没有可分享的应用）时，调用方降级成「复制 JSON 文本 + 给出
/// 文件路径」，不说成成功。
class HaikuoExportService {
  const HaikuoExportService({this.baseDir});

  /// 测试注入：导出根目录。为空时用应用文档目录（真机路径）。
  final Directory? baseDir;

  /// 导出目录：`<根>/haikuo_exports`。
  Future<Directory> exportDir() async {
    final root = baseDir ?? await getApplicationDocumentsDirectory();
    final dir = Directory('${root.path}/haikuo_exports');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 单条规则 → `.json` 文件。内容优先用规则原始 JSON（原样），
  /// 原始文本不是合法 JSON 时用 [HaikuoProgram.toJson] 重建。
  Future<File> writeRuleFile(HaikuoProgram program) async {
    final dir = await exportDir();
    final name = _safeName(program.name);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final file = File('${dir.path}/海阔规则-$name-$stamp.json');
    await file.writeAsString(_ruleJson(program), flush: true);
    return file;
  }

  /// 多条规则 → 一个 zip，里面一条一个 `.json`（同名自动加序号）。
  Future<File> writeRulesZip(List<HaikuoProgram> programs) async {
    final dir = await exportDir();
    final stamp = DateTime.now();
    final file = File(
      '${dir.path}/海阔规则-导出-${_stamp(stamp)}.zip',
    );
    final archive = Archive();
    final used = <String>{};
    for (final program in programs) {
      var name = '${_safeName(program.name)}.json';
      var i = 2;
      while (!used.add(name)) {
        name = '${_safeName(program.name)}($i).json';
        i++;
      }
      final bytes = utf8.encode(_ruleJson(program));
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }
    // 附一份清单，方便人肉核对导出了哪些、什么时候导的
    final manifest = const JsonEncoder.withIndent('  ').convert({
      'name': '海阔规则导出',
      'version': 1,
      'exportedAt': stamp.toIso8601String(),
      'count': programs.length,
      'titles': [for (final p in programs) p.name],
    });
    final manifestBytes = utf8.encode(manifest);
    archive.addFile(
      ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
    );
    final bytes = ZipEncoder().encode(archive);
    if (bytes == null) {
      throw const FormatException('打包失败');
    }
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// 调系统分享面板把文件发出去。返回 true = 面板真的调起来了。
  Future<bool> shareFile(File file, {String title = '海阔规则'}) async {
    try {
      final result = await share_plus.Share.shareXFiles(
        [share_plus.XFile(file.path)],
        subject: title,
        text: '',
      );
      return result.status != share_plus.ShareResultStatus.unavailable;
    } catch (_) {
      return false;
    }
  }

  /// 规则 JSON 文本（导出与「复制 JSON」共用）。
  String _ruleJson(HaikuoProgram program) {
    final raw = program.rawJson.trim();
    if (raw.isNotEmpty) {
      try {
        if (jsonDecode(raw) is Map) return raw;
      } on FormatException {
        // 原始文本不是合法 JSON，往下重建
      }
    }
    return const JsonEncoder.withIndent('  ').convert(program.toJson());
  }

  /// 文件名安全化：去掉路径分隔符与 Windows/Android 都忌的字符，
  /// 空白折叠，长度收到 60 字以内（留出时间戳与后缀的位置）。
  String _safeName(String raw) {
    var name = haikuoSafeFileName(raw) ?? '';
    if (name.isEmpty) name = '未命名规则';
    return name.length > 60 ? name.substring(0, 60) : name;
  }

  String _stamp(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }
}
