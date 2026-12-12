/// 网盘离线弹窗（2026-12-12 用户令）：网盘页签左上角头像
/// 点击跳出与站点列表同形态的居中弹窗，但内容不是站点
/// 列表——是离线输入框面板（磁力输入＋一键全部离线＋
/// 种子目录扫描/导入＋配额与任务列表，115/PikPak 按
/// 登录态切换）。影视/短剧/听书/小说/漫画头像弹窗仍是
/// 各区站点列表，不受影响（分流在 zone_source_gate）。
///
/// 主体复用 [CloudPan115OfflinePage] 的 embedded 形态，
/// 剪贴板自动填充、提交清框、已处理不反复填、种子扫描
/// 去重、长按删任务等既定口径全在主体里，弹窗只负责
/// 形态（XP 壳与站点列表弹窗同款）。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../widgets/xp/xp_dialog.dart';
import 'cloud_pan115_offline_page.dart';

/// 打开网盘离线弹窗。[initialTarget] 给网盘卡片入口用
/// （115 卡片落 115、PikPak 卡片落 PikPak），头像入口
/// 不传（115 登录优先）。注入接缝供组件测试。
Future<void> showPanOfflineDialog(
  BuildContext context, {
  PanOfflineTarget? initialTarget,
  Pan115TasksLoader? loadTasks,
  Pan115QuotaLoader? loadQuota,
  Pan115FileSearcher? searchFiles,
  Pan115FileOpener? openFile,
  Pan115MagnetSubmitter? submitMagnet,
  Pan115MagnetSubmitter? pikpakSubmit,
  Pan115ClipboardReader? readClipboard,
  Pan115TorrentPicker? pickTorrents,
  Pan115TorrentScanner? scanTorrents,
  PanOfflineTargetsLoader? loadTargets,
  Pan115TaskDeleter? deleteTask,
}) {
  final screenHeight = MediaQuery.of(context).size.height;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => XpAlertDialog(
      title: const Text('网盘离线'),
      contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      content: SizedBox(
        key: const ValueKey('pan-offline-panel'),
        width: double.maxFinite,
        // 与站点列表弹窗同量级（屏高六成上下），任务多时
        // 面板内滚动，不撑满屏。
        height: math.min(screenHeight * 0.66, 620),
        child: CloudPan115OfflinePage(
          embedded: true,
          showProviderSwitch: true,
          initialTarget: initialTarget,
          loadTasks: loadTasks,
          loadQuota: loadQuota,
          searchFiles: searchFiles,
          openFile: openFile,
          submitMagnet: submitMagnet,
          pikpakSubmit: pikpakSubmit,
          readClipboard: readClipboard,
          pickTorrents: pickTorrents,
          scanTorrents: scanTorrents,
          loadTargets: loadTargets,
          deleteTask: deleteTask,
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('pan-offline-panel-close'),
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}
