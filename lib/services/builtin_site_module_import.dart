import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart' as share_plus;

import 'builtin_site_modules.dart';
import 'file_text_picker.dart';

/// 内置站点模块的外部安装 / 更新 / 导出（2026-12-08 用户令）。
///
/// 用户从手机任意位置选文件：`.json`（单个站、`{sites:[…]}` 包、数组都吃）
/// 或 `.zip`（里面一个 json 一个站，多个包一起也行）。同 id 已存在就是
/// **替换更新**——桥、分类、版本都以新文件为准。
///
/// 导出写应用文档目录 `site_module_exports/`，再调系统分享面板发出去；
/// 分享面板起不来时把文件路径原样交回去，不说成已发出。

class BuiltinSiteModuleImport {
  const BuiltinSiteModuleImport._();

  /// 选文件并安装。用户取消返回 null（调用方不用提示）。
  static Future<BuiltinSiteImportResult?> pickAndInstall() async {
    final files = await pickRawFiles(label: '站点模块');
    if (files.isEmpty) return null;
    var installed = 0;
    var replaced = 0;
    var failed = 0;
    final messages = <String>[];
    for (final file in files) {
      try {
        final bytes = await File(file.path).readAsBytes();
        for (final text in _textsFromBytes(file.name, bytes, messages)) {
          final result = await BuiltinSiteModules.installFromText(text);
          installed += result.installed;
          replaced += result.replaced;
          failed += result.failed;
          messages.addAll(result.messages);
        }
      } catch (error) {
        failed++;
        messages.add('${file.name}：读取失败');
      }
    }
    return BuiltinSiteImportResult(
      installed: installed,
      replaced: replaced,
      failed: failed,
      messages: messages,
    );
  }

  /// 一个文件里可能有多份模块文本（zip 一包多个 json）。
  static List<String> _textsFromBytes(
    String name,
    List<int> bytes,
    List<String> messages,
  ) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.zip')) {
      final out = <String>[];
      try {
        final archive = ZipDecoder().decodeBytes(bytes);
        for (final entry in archive) {
          if (!entry.isFile) continue;
          if (!entry.name.toLowerCase().endsWith('.json')) continue;
          try {
            out.add(utf8.decode(entry.content as List<int>, allowMalformed: true));
          } catch (_) {
            messages.add('${entry.name}：解压后读取失败');
          }
        }
      } catch (_) {
        messages.add('$name：不是可读的 zip');
      }
      if (out.isEmpty) messages.add('$name：压缩包里没有 json');
      return out;
    }
    return [decodePickedText(bytes)];
  }

  /// 导出已安装的模块（一个站一个 json 打成一个 zip）并弹分享面板。
  ///
  /// 只导一个站时给单份 `.json`，多个给 `.zip`。
  static Future<File> exportInstalled({List<String>? ids}) async {
    final root = await getApplicationDocumentsDirectory();
    final dir = Directory('${root.path}/site_module_exports');
    if (!await dir.exists()) await dir.create(recursive: true);
    final stamp = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final tag =
        '${stamp.year}${two(stamp.month)}${two(stamp.day)}-${two(stamp.hour)}${two(stamp.minute)}';

    final wanted = ids == null
        ? [for (final module in BuiltinSiteModules.all) module.id]
        : ids;
    if (wanted.length == 1) {
      final text = BuiltinSiteModules.moduleJson(wanted.first);
      if (text == null) {
        throw StateError('站点模块不存在');
      }
      final module = BuiltinSiteModules.byId(wanted.first);
      final file = File('${dir.path}/站点模块-${module?.name ?? wanted.first}-$tag.json');
      await file.writeAsString(text, flush: true);
      return file;
    }
    final archive = Archive();
    final used = <String>{};
    for (final id in wanted) {
      final text = BuiltinSiteModules.moduleJson(id);
      if (text == null) continue;
      final module = BuiltinSiteModules.byId(id);
      var name = '${module?.name ?? id}.json';
      var i = 2;
      while (!used.add(name)) {
        name = '${module?.name ?? id}-$i.json';
        i++;
      }
      final data = utf8.encode(text);
      archive.addFile(ArchiveFile(name, data.length, data));
    }
    final file = File('${dir.path}/站点模块-导出-$tag.zip');
    await file.writeAsBytes(ZipEncoder().encode(archive), flush: true);
    return file;
  }

  /// 弹系统分享面板发文件；起不来返回 false（调用方给路径兜底）。
  static Future<bool> share(File file) async {
    try {
      final result = await share_plus.Share.shareXFiles(
        [share_plus.XFile(file.path)],
        text: '站点模块',
      );
      return result.status != share_plus.ShareResultStatus.unavailable;
    } catch (_) {
      return false;
    }
  }
}
