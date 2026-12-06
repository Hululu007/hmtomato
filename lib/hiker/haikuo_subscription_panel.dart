import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:fqapp/widgets/xp/xp_dialog.dart';
import 'package:fqapp/widgets/xp/xp_window_kit.dart';

import 'haikuo_clipboard.dart';
import 'haikuo_program.dart';
import 'haikuo_store.dart';
import 'haikuo_subscription.dart';
import 'hiker_sites.dart';

/// 订阅与更新面板（XP 样式弹窗）：列出已登记的订阅，逐条或
/// 全部「检查更新」——源里版本更高时弹 XP 确认窗，确认了才
/// 原位更新（同名替换、登记版本随之推进）；不做后台轮询。
/// 另带「导出订阅单元」：把本地规则导成带 version 的整条
/// 规则 JSON 复制出去，对方放到一个地址上即可被订阅。
///
/// 关闭时回带本次更新成功的海阔站 id（调用方落区定位用）。
class HaikuoSubscriptionPanel extends StatefulWidget {
  const HaikuoSubscriptionPanel({
    super.key,
    required this.store,
    required this.subscriptions,
  });

  final HaikuoStore store;
  final HaikuoSubscriptionStore subscriptions;

  @override
  State<HaikuoSubscriptionPanel> createState() =>
      _HaikuoSubscriptionPanelState();
}

class _HaikuoSubscriptionPanelState extends State<HaikuoSubscriptionPanel> {
  List<HaikuoSubscription> _subs = const [];
  List<HaikuoProgram> _programs = const [];
  final Map<String, String> _status = {};
  final Set<String> _checking = {};
  final List<String> _updatedIds = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final subs = await widget.subscriptions.list();
    final programs = await widget.store.list();
    if (!mounted) return;
    setState(() {
      _subs = subs;
      _programs = programs;
      _loading = false;
    });
  }

  Future<void> _checkOne(HaikuoSubscription sub) async {
    if (_checking.contains(sub.programId)) return;
    setState(() {
      _checking.add(sub.programId);
      _status[sub.programId] = '正在检查…';
    });
    final check = await widget.subscriptions.check(sub);
    if (!mounted) return;
    setState(() => _checking.remove(sub.programId));
    if (check.error.isNotEmpty) {
      setState(() => _status[sub.programId] = check.error);
      return;
    }
    if (!check.hasUpdate) {
      setState(() => _status[sub.programId] = '已是最新（v${sub.version}）');
      return;
    }
    final remote = check.remote!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => XpAlertDialog(
        key: const ValueKey('hiker-sub-update-dialog'),
        title: const Text(
          '发现新版本',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        content: Text(
          '「${sub.name}」有新版本：v${sub.version} → v${remote.version}。\n'
          '更新会原位替换本地这条规则，是否更新？',
          style: const TextStyle(fontSize: 14),
        ),
        actions: [
          TextButton(
            key: const ValueKey('hiker-sub-update-cancel'),
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey('hiker-sub-update-ok'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('更新'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      if (mounted) {
        setState(() => _status[sub.programId] = '有新版本 v${remote.version}，未更新');
      }
      return;
    }
    try {
      final result = await widget.subscriptions.applyUpdate(check);
      final landed = [...result.added, ...result.updated];
      _updatedIds.addAll([for (final p in landed) hikerSiteIdOf(p)]);
      if (!mounted) return;
      setState(() => _status[sub.programId] = '已更新到 v${remote.version}');
      await _load();
    } on HaikuoFormatException catch (e) {
      if (mounted) setState(() => _status[sub.programId] = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _status[sub.programId] = '更新失败，请稍后再试');
      }
    }
  }

  Future<void> _checkAll() async {
    for (final sub in List.of(_subs)) {
      await _checkOne(sub);
    }
  }

  Future<void> _removeSub(HaikuoSubscription sub) async {
    await widget.subscriptions.remove(sub.programId);
    if (!mounted) return;
    setState(() {
      _subs = [
        for (final s in _subs)
          if (s.programId != sub.programId) s,
      ];
      _status.remove(sub.programId);
    });
  }

  Future<void> _exportUnit(HaikuoProgram program) async {
    final unit = buildSubscriptionUnitJson(program);
    await Clipboard.setData(ClipboardData(text: unit));
    await markHaikuoSelfCopiedText(unit);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          '「${program.name}」的订阅单元已复制：把内容放到一个地址上，'
          '对方用那个地址导入即可登记订阅、后续检查更新',
        ),
        duration: const Duration(seconds: 5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return XpAlertDialog(
      key: const ValueKey('hiker-sub-dialog'),
      title: const Text(
        '订阅与更新',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      scrollable: true,
      content: _loading
          ? const Row(
              children: [
                CircularProgressIndicator(color: XpPalette.iconAccent),
                SizedBox(width: 16),
                Text('正在读取订阅…', style: TextStyle(fontSize: 14)),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  '已登记的订阅',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                if (_subs.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      '还没有订阅。用「填链接」导入带版本号的规则后会自动登记，'
                      '之后在这里检查更新。',
                      style: TextStyle(fontSize: 13),
                    ),
                  ),
                for (final sub in _subs)
                  ListTile(
                    key: ValueKey('hiker-sub-item-${sub.programId}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(sub.name, style: const TextStyle(fontSize: 14)),
                    subtitle: Text(
                      '当前 v${sub.version} · ${_hostOf(sub.sourceUrl)}'
                      '${_status[sub.programId] == null ? '' : '\n${_status[sub.programId]}'}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          key: ValueKey('hiker-sub-check-${sub.programId}'),
                          onPressed: _checking.contains(sub.programId)
                              ? null
                              : () => unawaited(_checkOne(sub)),
                          child: const Text('检查更新'),
                        ),
                        IconButton(
                          key: ValueKey('hiker-sub-remove-${sub.programId}'),
                          icon: const Icon(Icons.delete_outline, size: 19),
                          tooltip: '取消订阅',
                          onPressed: () => unawaited(_removeSub(sub)),
                        ),
                      ],
                    ),
                  ),
                if (_subs.length > 1)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      key: const ValueKey('hiker-sub-check-all'),
                      onPressed: _checking.isEmpty ? _checkAll : null,
                      child: const Text('全部检查更新'),
                    ),
                  ),
                const Divider(height: 20),
                const Text(
                  '导出订阅单元',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    '点一条本地规则，把它导成带版本号的订阅单元复制出去。',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                for (final program in _programs)
                  ListTile(
                    key: ValueKey('hiker-sub-export-${program.id}'),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      program.name,
                      style: const TextStyle(fontSize: 14),
                    ),
                    subtitle: Text(
                      program.version.isEmpty
                          ? '无版本号（导出时记为 1）'
                          : 'v${program.version}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: const Icon(
                      Icons.copy_outlined,
                      color: XpPalette.iconAccent,
                      size: 18,
                    ),
                    onTap: () => unawaited(_exportUnit(program)),
                  ),
              ],
            ),
      actions: [
        TextButton(
          key: const ValueKey('hiker-sub-close'),
          onPressed: () => Navigator.pop(context, _updatedIds),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  String _hostOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    return uri.host;
  }
}
