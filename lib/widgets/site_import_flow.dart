import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../hiker/haikuo_backup_import.dart';
import '../hiker/haikuo_clipboard.dart';
import '../hiker/haikuo_codec.dart';
import '../hiker/haikuo_lan_sync_panel.dart';
import '../hiker/haikuo_program.dart';
import '../hiker/haikuo_store.dart';
import '../hiker/haikuo_subscription.dart';
import '../hiker/haikuo_subscription_panel.dart';
import '../hiker/hiker_sites.dart';
import '../services/file_text_picker.dart';
import '../services/local_file_import.dart';
import '../services/source_registry.dart';
import '../services/sql_text_stream.dart' show importFailureZh;
import 'package:fqapp/widgets/hiker_import_progress_dialog.dart';
import 'package:fqapp/widgets/xp/xp_dialog.dart';
import 'package:fqapp/widgets/xp/xp_window_kit.dart';

/// 切站弹窗 + 钮的导入分流（2026-11-29 用户令，照魔蚁站点列表
/// 同位钮的形态）：点 + 先关切站弹窗 → 本框选路（本地多选 /
/// 远程配置）→ 导完由调用方重开切站弹窗、落到新站所在区并
/// 滚动定位。全程不跳任何管理页。
///
/// 机器全是现行已有件，不另造解析器：
/// - 本地多选走 [LocalFileImportService]（与站源管理页「批量
///   导入本地文件」同一条链：按扩展名 + 内容嗅探分流到登记表
///   既有解析器、逐个登记、单个失败不中断、最后汇总）；
/// - 远程配置走登记表的 TVBox 配置导入器：地址 →
///   [SourceRegistry.addRemoteJson]（拉取后按站整批展开），
///   本地文件 → [SourceRegistry.addLocalTvboxConfig]（同一套
///   展开循环，来源换成文件文本）。
/// 失败一律给中文原因（[importFailureZh] 清洗），不露英文原文。

/// 一次导入流的结果：新登记的站 id（按登记顺序）。
/// 调用方拿它在重算的弹窗条目表里找第一个命中的站，落区定位。
class SiteImportFlowResult {
  const SiteImportFlowResult(this.importedSiteIds);

  final List<String> importedSiteIds;

  bool get hasImported => importedSiteIds.isNotEmpty;
}

/// 跑完整条分流：分流框 → 本地多选或远程配置（含各自的进度 /
/// 汇总 / 成功提示框）。用户取消或没导成任何站时返回空结果。
/// [includeHikerRoute] 只在影视区两个调用点传 true：分流框多出
/// 「导入海阔规则」一路（文件/口令/链接），导完的海阔站 id 带
/// `hiker:` 前缀回给调用方落插件区定位；其余区不传、行为不变。
Future<SiteImportFlowResult> runSiteImportFlow(
  BuildContext context, {
  bool includeHikerRoute = false,
  HaikuoStore? haikuoStoreOverride,
}) async {
  final route = await showDialog<String>(
    context: context,
    builder: (dialogContext) => XpAlertDialog(
      key: const ValueKey('site-import-route-dialog'),
      title: const Text(
        '导入站点',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            key: const ValueKey('site-import-route-local'),
            leading: const Icon(Icons.folder_open, color: XpPalette.iconAccent),
            title: const Text('导入本地文件', style: TextStyle(fontSize: 15)),
            subtitle: const Text(
              '从手机里选 .py/.json/.html/.db 文件，可多选批量导入',
              style: TextStyle(fontSize: 12),
            ),
            onTap: () => Navigator.pop(dialogContext, 'local'),
          ),
          if (includeHikerRoute)
            ListTile(
              key: const ValueKey('site-import-route-hiker'),
              leading: const Icon(
                Icons.waves_outlined,
                color: XpPalette.iconAccent,
              ),
              title: const Text('导入海阔规则', style: TextStyle(fontSize: 15)),
              subtitle: const Text(
                '海阔小程序规则：选文件、粘贴口令或填链接，导入后进站点列表「扩展区」',
                style: TextStyle(fontSize: 12),
              ),
              onTap: () => Navigator.pop(dialogContext, 'hiker'),
            ),
          ListTile(
            key: const ValueKey('site-import-route-remote'),
            leading: const Icon(
              Icons.cloud_download_outlined,
              color: XpPalette.iconAccent,
            ),
            title: const Text('添加远程配置', style: TextStyle(fontSize: 15)),
            subtitle: const Text(
              '填 TVBox 配置地址或选本地配置文件',
              style: TextStyle(fontSize: 12),
            ),
            onTap: () => Navigator.pop(dialogContext, 'remote'),
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('site-import-route-cancel'),
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('取消'),
        ),
      ],
    ),
  );
  if (route == null || !context.mounted) {
    return const SiteImportFlowResult([]);
  }
  if (route == 'local') return _importLocalFilesFlow(context);
  if (route == 'hiker') {
    return _importHikerFlow(context, storeOverride: haikuoStoreOverride);
  }
  return _importRemoteConfigFlow(context);
}

/// 海阔规则支路：子选（选文件 / 粘贴口令 / 填链接）→ 海阔仓库
/// 同一条导入链 → 汇总框。导成的站 id 带 `hiker:` 前缀返回，
/// 调用方重开弹窗时落插件区定位。storeOverride 仅测试注入用。
Future<SiteImportFlowResult> _importHikerFlow(
  BuildContext context, {
  HaikuoStore? storeOverride,
}) async {
  final store = storeOverride ?? haikuoStore;
  final sub = await showDialog<String>(
    context: context,
    builder: (dialogContext) => XpAlertDialog(
      key: const ValueKey('hiker-import-route-dialog'),
      title: const Text(
        '导入海阔规则',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            key: const ValueKey('hiker-import-route-file'),
            leading: const Icon(Icons.folder_open, color: XpPalette.iconAccent),
            title: const Text('选文件', style: TextStyle(fontSize: 15)),
            subtitle: const Text(
              '规则 JSON / 口令文本 / zip 备份包 / hiker_*.db 数据库',
              style: TextStyle(fontSize: 12),
            ),
            onTap: () => Navigator.pop(dialogContext, 'file'),
          ),
          ListTile(
            key: const ValueKey('hiker-import-route-code'),
            leading: const Icon(
              Icons.content_paste,
              color: XpPalette.iconAccent,
            ),
            title: const Text('粘贴口令', style: TextStyle(fontSize: 15)),
            subtitle: const Text(
              '海阔 ￥ 口令、rule:// 或规则 JSON 文本',
              style: TextStyle(fontSize: 12),
            ),
            onTap: () => Navigator.pop(dialogContext, 'code'),
          ),
          ListTile(
            key: const ValueKey('hiker-import-route-url'),
            leading: const Icon(Icons.link, color: XpPalette.iconAccent),
            title: const Text('填链接', style: TextStyle(fontSize: 15)),
            subtitle: const Text(
              '规则文件的 http(s) 地址；带版本号的规则自动登记订阅',
              style: TextStyle(fontSize: 12),
            ),
            onTap: () => Navigator.pop(dialogContext, 'url'),
          ),
          ListTile(
            key: const ValueKey('hiker-import-route-lan'),
            leading: const Icon(Icons.wifi, color: XpPalette.iconAccent),
            title: const Text('局域网同步', style: TextStyle(fontSize: 15)),
            subtitle: const Text(
              '本机开接收端，同一局域网的设备把规则推过来，确认后入库',
              style: TextStyle(fontSize: 12),
            ),
            onTap: () => Navigator.pop(dialogContext, 'lan'),
          ),
          ListTile(
            key: const ValueKey('hiker-import-route-subs'),
            leading: const Icon(
              Icons.system_update_alt,
              color: XpPalette.iconAccent,
            ),
            title: const Text('订阅与更新', style: TextStyle(fontSize: 15)),
            subtitle: const Text(
              '检查已订阅规则的更新，或把本地规则导成订阅单元分享',
              style: TextStyle(fontSize: 12),
            ),
            onTap: () => Navigator.pop(dialogContext, 'subs'),
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('hiker-import-route-cancel'),
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('取消'),
        ),
      ],
    ),
  );
  if (sub == null || !context.mounted) {
    return const SiteImportFlowResult([]);
  }
  final importedIds = <String>[];
  final failures = <String>[];
  final replacedNames = <String>[];
  final batchSummaries = <String>[];
  var importedCount = 0;

  void collect(HaikuoImportResult result) {
    importedCount += result.total;
    for (final program in [...result.added, ...result.updated]) {
      importedIds.add(hikerSiteIdOf(program));
    }
    replacedNames.addAll(result.replacedNames);
    failures.addAll(result.notes);
  }

  void collectBatch(HaikuoBatchImportReport report) {
    importedCount += report.importedPrograms.length;
    for (final program in report.importedPrograms) {
      importedIds.add(hikerSiteIdOf(program));
    }
    replacedNames.addAll(report.replacedNames);
    batchSummaries.add(report.summaryText);
  }

  try {
    switch (sub) {
      case 'file':
        // 选文件不过滤类型：`.db` 在安卓 MIME 表里没有对应项，按扩展名
        // 过滤会让备份库整片灰掉、根本选不中；也不在这里读字节，
        // 一百多 MB 的备份包一读就闪退（只回路径，下面流式导入）。
        final picked = await pickRawFiles(label: '海阔规则 / 备份包');
        if (picked.isEmpty) break;
        final progress = ValueNotifier<HikerImportProgress>(
          const HikerImportProgress(),
        );
        var cancelRequested = false;
        final navigator = Navigator.of(context);
        unawaited(
          showDialog<void>(
            context: context,
            barrierDismissible: false,
            builder: (_) => HikerImportProgressDialog(
              progress: progress,
              fileName: picked.length == 1 ? picked.first.name : null,
              onCancel: () {
                cancelRequested = true;
                progress.value = progress.value.copyWith(
                  stage: '正在取消…',
                  cancelling: true,
                );
              },
            ),
          ),
        );
        final importer = HaikuoBackupImporter(store: store);
        try {
          for (final file in picked) {
            if (cancelRequested) break;
            try {
              final result = await importer.importPath(
                file.path,
                origin: '文件：${file.name}',
                onProgress: (stage, done, total) {
                  progress.value = progress.value.copyWith(
                    stage: stage,
                    done: done,
                    total: total,
                  );
                },
                cancelled: () => cancelRequested,
              );
              collect(result);
            } on HaikuoImportCancelled {
              cancelRequested = true;
            } on HaikuoFormatException catch (e) {
              // 整文件解析不成时再试成段口令批量：文本里有多条口令
              // （小程序：名称＋口令成段）就逐条导，一条失败不挡其余。
              var handled = false;
              try {
                final size = await File(file.path).length();
                if (size <= 8 * 1024 * 1024) {
                  final bytes = await File(file.path).readAsBytes();
                  final candidates = HaikuoClipboardScan.extract(
                    HaikuoCodec.decodeText(bytes),
                  );
                  if (candidates.isNotEmpty) {
                    collectBatch(
                      await importHaikuoCandidates(
                        store,
                        candidates,
                        origin: '文件',
                      ),
                    );
                    handled = true;
                  }
                }
              } catch (_) {
                // 读不动就当整文件导入失败处理
              }
              if (!handled) failures.add('「${file.name}」${e.message}');
            } catch (e) {
              failures.add('「${file.name}」导入失败');
            }
          }
        } finally {
          navigator.pop();
          progress.dispose();
        }
        if (cancelRequested && importedCount == 0) {
          failures.add('已取消导入');
        }
      case 'code':
        final text = await _promptHikerText(
          context,
          title: '粘贴海阔口令',
          hint: '把 ￥ 口令、rule:// 或规则 JSON 粘贴到这里',
          actionLabel: '导入',
        );
        if (text != null && text.trim().isNotEmpty) {
          // 粘贴里有多条口令（成段格式）时走批量：逐条同名替换、
          // 一条失败不挡其余、完事中文汇总；单条仍走老路整段导入。
          final candidates = HaikuoClipboardScan.extract(text);
          if (candidates.length >= 2) {
            collectBatch(
              await importHaikuoCandidates(
                store,
                candidates,
                origin: '口令',
              ),
            );
          } else {
            collect(await store.importText(text, origin: '口令'));
          }
        }
      case 'url':
        final url = await _promptHikerText(
          context,
          title: '填规则链接',
          hint: 'https://… 规则文件地址',
          actionLabel: '导入',
        );
        if (url != null && url.trim().isNotEmpty) {
          final sourceUrl = url.trim();
          final result = await store.importUrl(sourceUrl);
          collect(result);
          // 订阅自动登记：经链接导入且带版本号的规则，登记成
          // 订阅（来源就是这个链接），之后可在「订阅与更新」
          // 里检查更新；登记失败不挡导入结果。
          final subscriptions = HaikuoSubscriptionStore(haikuoStore: store);
          for (final program in [...result.added, ...result.updated]) {
            if (program.version.trim().isEmpty) continue;
            try {
              await subscriptions.register(
                program: program,
                sourceUrl: sourceUrl,
              );
            } catch (_) {
              // 登记是附带动作，失败不报、不挡导入
            }
          }
        }
      case 'lan':
        final ids = await showDialog<List<String>>(
          context: context,
          builder: (_) => HaikuoLanSyncPanel(store: store),
        );
        if (ids != null) {
          importedIds.addAll(ids);
          importedCount += ids.length;
        }
      case 'subs':
        final ids = await showDialog<List<String>>(
          context: context,
          builder: (_) => HaikuoSubscriptionPanel(
            store: store,
            subscriptions: HaikuoSubscriptionStore(haikuoStore: store),
          ),
        );
        if (ids != null) {
          importedIds.addAll(ids);
          importedCount += ids.length;
        }
    }
  } on HaikuoFormatException catch (e) {
    failures.add(e.message);
  } catch (_) {
    failures.add('导入失败，请换个文件或口令再试');
  }
  if (!context.mounted) return SiteImportFlowResult(importedIds);
  if (importedCount > 0) {
    await _showImportMessageDialog(
      context,
      '导入完成',
      '已导入 $importedCount 个海阔站，在站点列表「扩展区」里'
      '${replacedNames.isEmpty || batchSummaries.isNotEmpty ? '' : '\n已替换同名规则 ${replacedNames.join('、')}'}'
      '${batchSummaries.isEmpty ? '' : '\n${batchSummaries.join('\n')}'}'
      '${failures.isEmpty ? '' : '\n另有 ${failures.length} 条没导成：${failures.first}'}',
    );
  } else if (batchSummaries.isNotEmpty) {
    await _showImportMessageDialog(context, '没导成', batchSummaries.join('\n'));
  } else if (failures.isNotEmpty) {
    await _showImportMessageDialog(context, '没导成', failures.first);
  }
  return SiteImportFlowResult(importedIds);
}

/// 口令/链接共用的单行（口令多行）输入框：确认回文本、取消回 null。
Future<String?> _promptHikerText(
  BuildContext context, {
  required String title,
  required String hint,
  required String actionLabel,
}) async {
  final controller = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (dialogContext) => XpAlertDialog(
      key: const ValueKey('hiker-import-text-dialog'),
      title: Text(
        title,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      content: TextField(
        key: const ValueKey('hiker-import-text-field'),
        controller: controller,
        maxLines: 5,
        minLines: 1,
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(fontSize: 13),
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('hiker-import-text-cancel'),
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('取消'),
        ),
        TextButton(
          key: const ValueKey('hiker-import-text-ok'),
          onPressed: () => Navigator.pop(dialogContext, controller.text),
          child: Text(actionLabel),
        ),
      ],
    ),
  );
  controller.dispose();
  return result;
}

/// 本地多选支路：选文件（多选）→ 进度框（第 i/N 个：文件名）→
/// 逐个登记 → 汇总框（成功/失败计数 + 未成功文件名与原因）。
Future<SiteImportFlowResult> _importLocalFilesFlow(BuildContext context) async {
  List<PickedTextFile> files;
  try {
    files = await pickTextFiles(
      label: '本地源文件',
      extensions: const ['py', 'json', 'html', 'htm', 'js', 'xbpq', 'db', 'zip'],
    );
  } catch (e) {
    if (context.mounted) {
      await _showImportMessageDialog(context, '选文件失败', importFailureZh(e));
    }
    return const SiteImportFlowResult([]);
  }
  if (files.isEmpty || !context.mounted) {
    return const SiteImportFlowResult([]);
  }
  final progressLabel = ValueNotifier<String>(
    '正在导入 第 1/${files.length} 个：${files.first.name}',
  );
  final navigator = Navigator.of(context);
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => XpAlertDialog(
        key: const ValueKey('site-import-progress-dialog'),
        content: Row(
          children: [
            const CircularProgressIndicator(color: XpPalette.iconAccent),
            const SizedBox(width: 16),
            Expanded(
              child: ValueListenableBuilder<String>(
                valueListenable: progressLabel,
                builder: (_, label, _) =>
                    Text(label, style: const TextStyle(fontSize: 14)),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  LocalImportBatchResult batch;
  try {
    batch = await LocalFileImportService.instance.importPickedFiles(
      files,
      onProgress: (index, total, fileName) {
        progressLabel.value = '正在导入 第 ${index + 1}/$total 个：$fileName';
      },
    );
  } finally {
    // 关进度框（它在导航栈顶）。
    navigator.pop();
  }
  if (!context.mounted) return SiteImportFlowResult(batch.importedSiteIds);
  await _showImportMessageDialog(context, '批量导入结果', batch.summaryText);
  return SiteImportFlowResult(batch.importedSiteIds);
}

/// 远程配置支路：「添加接口」框（配置名称选填 + 接口地址 +
/// 选择本地文件二选一）→ 整批登记 → 成功弹「已导入「{名}」」；
/// 失败原因写回框内（弹窗层级上 SnackBar 会被盖住），不关框、
/// 可改了重试。
Future<SiteImportFlowResult> _importRemoteConfigFlow(
  BuildContext context,
) async {
  final outcome = await showDialog<({List<String> ids, String name})>(
    context: context,
    builder: (_) => const _RemoteConfigDialog(),
  );
  if (outcome == null || !context.mounted) {
    return const SiteImportFlowResult([]);
  }
  await _showImportMessageDialog(context, '导入完成', '已导入「${outcome.name}」');
  return SiteImportFlowResult(outcome.ids);
}

Future<void> _showImportMessageDialog(
  BuildContext context,
  String title,
  String message,
) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => XpAlertDialog(
      key: const ValueKey('site-import-message-dialog'),
      title: Text(
        title,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      content: Text(message, style: const TextStyle(fontSize: 14)),
      actions: [
        TextButton(
          key: const ValueKey('site-import-message-ok'),
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}

/// 「添加接口」框（远程配置）：三口——配置名称（选填）、接口
/// 地址、选择本地文件（与地址二选一，选后显示文件名）；底部
/// 说明「支持在线配置链接或本地 JSON 文件」。提交走登记表的
/// TVBox 配置导入器整批展开登记。
class _RemoteConfigDialog extends StatefulWidget {
  const _RemoteConfigDialog();

  @override
  State<_RemoteConfigDialog> createState() => _RemoteConfigDialogState();
}

class _RemoteConfigDialogState extends State<_RemoteConfigDialog> {
  final _nameController = TextEditingController();
  final _urlController = TextEditingController();

  /// 选到的本地配置文件（与接口地址二选一，选了文件就用文件）。
  ({String name, String content})? _pickedFile;
  String _error = '';
  bool _submitting = false;

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _pickLocalFile() async {
    try {
      final picked = await pickTextFile(
        label: '配置文件',
        extensions: const ['json', 'txt'],
      );
      if (picked == null || !mounted) return;
      setState(() {
        _pickedFile = picked;
        _urlController.clear();
        _error = '';
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = '选文件失败：${importFailureZh(e)}');
      }
    }
  }

  Future<void> _submit() async {
    final url = _urlController.text.trim();
    final picked = _pickedFile;
    if (picked == null && url.isEmpty) {
      setState(() => _error = '填一个配置地址，或选一个本地配置文件');
      return;
    }
    setState(() {
      _submitting = true;
      _error = '';
    });
    try {
      final registry = SourceRegistry.instance;
      final parent = picked != null
          ? await registry.addLocalTvboxConfig(
              picked.content,
              fileName: picked.name,
            )
          : await registry.addRemoteJson(_nameController.text, url);
      // 子站才是弹窗里能落区定位的站（父条目是配置容器）：
      // 子站在前、父条目兜底。
      final children = [
        for (final entry in registry.custom)
          if (entry.extra['remoteConfigId'] == parent.id) entry.id,
      ];
      final displayName = _nameController.text.trim().isEmpty
          ? parent.name
          : _nameController.text.trim();
      if (!mounted) return;
      Navigator.pop(context, (
        ids: [...children, parent.id],
        name: displayName,
      ));
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = importFailureZh(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final picked = _pickedFile;
    return XpAlertDialog(
      key: const ValueKey('site-import-remote-dialog'),
      title: const Text(
        '添加接口',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const ValueKey('site-import-remote-name'),
              controller: _nameController,
              style: const TextStyle(fontSize: 14),
              decoration: const InputDecoration(labelText: '配置名称（选填）'),
            ),
            TextField(
              key: const ValueKey('site-import-remote-url'),
              controller: _urlController,
              style: const TextStyle(fontSize: 14),
              decoration: const InputDecoration(
                labelText: '接口地址',
                hintText: '在线配置 URL 或本地文件',
              ),
              onChanged: (value) {
                // 地址与本地文件二选一：手填地址后清掉已选文件。
                if (value.trim().isNotEmpty && _pickedFile != null) {
                  setState(() => _pickedFile = null);
                }
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                OutlinedButton(
                  key: const ValueKey('site-import-remote-pick'),
                  onPressed: _submitting ? null : _pickLocalFile,
                  child: const Text('选择本地文件'),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    picked?.name ?? '',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text('支持在线配置链接或本地 JSON 文件', style: TextStyle(fontSize: 12)),
            if (_error.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                _error,
                key: const ValueKey('site-import-remote-error'),
                style: const TextStyle(
                  color: XpPalette.destructiveInk,
                  fontSize: 13,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('site-import-remote-cancel'),
          onPressed: _submitting ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        TextButton(
          key: const ValueKey('site-import-remote-submit'),
          onPressed: _submitting ? null : _submit,
          child: Text(_submitting ? '添加中…' : '添加'),
        ),
      ],
    );
  }
}
