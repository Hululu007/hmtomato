import 'dart:async';

import 'package:flutter/material.dart';

import 'package:fqapp/cloud_drive/qr_code_widget.dart';
import 'package:fqapp/widgets/xp/xp_dialog.dart';
import 'package:fqapp/widgets/xp/xp_window_kit.dart';

import 'haikuo_lan_sync.dart';
import 'haikuo_program.dart';
import 'haikuo_store.dart';
import 'hiker_sites.dart';

/// 局域网同步面板（XP 样式弹窗）：开关一开，本机在局域网临时
/// 开接收端并给出地址＋二维码；同网设备打开地址把规则文件 /
/// 口令推过来，每份都先经 [confirmAndImport] 的 XP 确认窗，
/// 点了导入才落库。关开关或关本窗即停监听。
///
/// 关闭时经 Navigator 回带本次导入成功的海阔站 id（调用方
/// 拿去落区定位）；标题栏 ✕ 关掉时回 null，按没导成处理。
class HaikuoLanSyncPanel extends StatefulWidget {
  const HaikuoLanSyncPanel({super.key, required this.store});

  final HaikuoStore store;

  /// 收到推送 → XP 确认窗把关 → 确认了才入库。
  ///
  /// 静态方法单列是为了让「不确认不入库」这条硬线能被组件
  /// 测试直接钉住（面板本体只管把推送转交到这里）。
  static Future<({bool imported, String message, List<String> siteIds})>
  confirmAndImport(
    BuildContext context, {
    required HaikuoStore store,
    required HaikuoLanPush push,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => XpAlertDialog(
        key: const ValueKey('hiker-lan-confirm-dialog'),
        title: const Text(
          '局域网收到规则',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        content: Text(
          '收到${push.describe}。\n确认后才会导入，取消就丢弃。',
          style: const TextStyle(fontSize: 14),
        ),
        actions: [
          TextButton(
            key: const ValueKey('hiker-lan-confirm-cancel'),
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey('hiker-lan-confirm-ok'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return (imported: false, message: '已取消，没导入', siteIds: const <String>[]);
    }
    try {
      final result = push.isText
          ? await store.importText(push.text!, origin: '局域网同步')
          : await store.importBytes(
              push.bytes!,
              origin: '局域网同步：${push.fileName}',
            );
      if (result.cancelled || result.total == 0) {
        return (
          imported: false,
          message: result.cancelled ? '已取消导入' : '没识别出可导入的规则',
          siteIds: const <String>[],
        );
      }
      final programs = [...result.added, ...result.updated];
      return (
        imported: true,
        message:
            '已导入 ${programs.length} 个海阔站：'
            '${programs.map((p) => p.name).join('、')}'
            '${result.replacedNames.isEmpty ? '' : '；已替换同名规则 ${result.replacedNames.join('、')}'}',
        siteIds: [for (final program in programs) hikerSiteIdOf(program)],
      );
    } on HaikuoFormatException catch (e) {
      return (imported: false, message: '导入失败：${e.message}', siteIds: const <String>[]);
    } catch (_) {
      return (imported: false, message: '导入失败，请换个文件或口令再试', siteIds: const <String>[]);
    }
  }

  @override
  State<HaikuoLanSyncPanel> createState() => _HaikuoLanSyncPanelState();
}

class _HaikuoLanSyncPanelState extends State<HaikuoLanSyncPanel> {
  final HaikuoLanSyncServer _server = HaikuoLanSyncServer();
  final List<String> _importedIds = [];
  bool _running = false;
  bool _busy = false;
  String? _url;
  String _status = '打开开关后，本机开始在局域网接收规则。';

  @override
  void initState() {
    super.initState();
    _server.onPush = (push) => unawaited(_onPush(push));
  }

  @override
  void dispose() {
    unawaited(_server.stop());
    super.dispose();
  }

  Future<void> _onPush(HaikuoLanPush push) async {
    if (!mounted) return;
    final outcome = await HaikuoLanSyncPanel.confirmAndImport(
      context,
      store: widget.store,
      push: push,
    );
    _importedIds.addAll(outcome.siteIds);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => XpAlertDialog(
        key: const ValueKey('hiker-lan-result-dialog'),
        title: const Text(
          '局域网同步',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        content: Text(outcome.message, style: const TextStyle(fontSize: 14)),
        actions: [
          TextButton(
            key: const ValueKey('hiker-lan-result-ok'),
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _toggle(bool on) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (on) {
        await _server.start();
        final ip = await haikuoLanLocalIp();
        if (!mounted) return;
        setState(() {
          _running = true;
          _url = ip == null
              ? null
              : 'http://$ip:${_server.port}${_server.basePath}/';
          _status = ip == null
              ? '接收已开启，但没取到局域网地址：确认手机已连上 WiFi 后重开本页。'
              : '接收中：用同一局域网的设备打开下面地址或扫码推送。';
        });
      } else {
        await _server.stop();
        if (!mounted) return;
        setState(() {
          _running = false;
          _url = null;
          _status = '接收已停。打开开关可再次接收。';
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _url = null;
        _status = '接收开启失败：局域网不可用，确认已连 WiFi 后再试。';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    return XpAlertDialog(
      key: const ValueKey('hiker-lan-dialog'),
      title: const Text(
        '局域网同步',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.wifi, color: XpPalette.iconAccent, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('接收开关', style: TextStyle(fontSize: 15)),
              ),
              Switch(
                key: const ValueKey('hiker-lan-switch'),
                value: _running,
                onChanged: _busy ? null : _toggle,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(_status, style: const TextStyle(fontSize: 13)),
          if (_running && url != null) ...[
            const SizedBox(height: 12),
            SelectableText(
              url,
              key: const ValueKey('hiker-lan-url'),
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            Center(
              child: QrCodeWidget(
                content: url,
                size: 176,
                fallback: const SizedBox.shrink(),
              ),
            ),
          ],
          const SizedBox(height: 12),
          const Text(
            '同一局域网的设备（安卓原版海阔或浏览器）打开上面地址，'
            '就能把规则文件或口令推过来。每份都会先弹窗等你确认，'
            '不会自动入库。关闭本窗或关开关即停止接收。',
            style: TextStyle(fontSize: 12),
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const ValueKey('hiker-lan-close'),
          onPressed: () => Navigator.pop(context, _importedIds),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
