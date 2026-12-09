import 'package:flutter/material.dart';

import '../services/follow_stats.dart';
import '../services/follow_store.dart';

/// 追番关注页（Momomo79 批2）。
///
/// 列表按 8 类筛选，未读角标 = 新增条目数；点行标已读，长按删关注。
/// 右上角「查新」只查到期的关注（6 小时一轮，同域名 30 分钟冷却）；
/// 查新器未接线时按钮提示「查新未接站源」，不写盘、不误报。
class FollowPage extends StatefulWidget {
  const FollowPage({super.key});

  @override
  State<FollowPage> createState() => _FollowPageState();
}

class _FollowPageState extends State<FollowPage> {
  FollowKind? _filter;
  bool _checking = false;

  List<FollowTarget> get _targets {
    final all = FollowStore.instance.records();
    final filter = _filter;
    if (filter == null) return all;
    return all.where((target) => target.kind == filter).toList();
  }

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      if (FollowStore.instance.checker == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('查新未接站源：先关注，到期后自动查新')),
          );
        }
        return;
      }
      final checked = await FollowStore.instance.checkDue();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(checked == 0 ? '没有到期的关注' : '已查新 $checked 条关注')),
        );
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _add() async {
    var kind = FollowKind.actress;
    final nameController = TextEditingController();
    final siteController = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('添加关注'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<FollowKind>(
              value: kind,
              decoration: const InputDecoration(labelText: '类型'),
              items: [
                for (final k in FollowKind.values)
                  DropdownMenuItem(value: k, child: Text(k.label)),
              ],
              onChanged: (value) {
                if (value != null) kind = value;
              },
            ),
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: '名字 / 标题',
                hintText: '如女优名、系列名、标签名',
              ),
            ),
            TextField(
              controller: siteController,
              decoration: const InputDecoration(
                labelText: '站点（可选）',
                hintText: '查新用的来源站名',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('关注'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final name = nameController.text.trim();
    if (name.isEmpty) return;
    await FollowStore.instance.toggle(
      kind: kind,
      targetKey: name,
      displayName: name,
      site: siteController.text.trim(),
    );
    if (mounted) setState(() {});
  }

  String _checkedLabel(FollowTarget target) {
    final last = target.lastCheckedAt;
    if (last == null) return '未查新（首查建基线，不计未读）';
    final hours = DateTime.now().difference(last).inHours;
    if (hours < 1) return '1小时内查过';
    return '$hours小时前查过';
  }

  @override
  Widget build(BuildContext context) {
    final store = FollowStore.instance;
    return Scaffold(
      appBar: AppBar(
        title: const Text('追番关注'),
        actions: [
          IconButton(
            icon: const Icon(Icons.mark_email_read_outlined),
            tooltip: '全部已读',
            onPressed: () async {
              await store.markAllRead();
              if (mounted) setState(() {});
            },
          ),
          IconButton(
            icon: _checking
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            tooltip: '查新（6小时一轮）',
            onPressed: _check,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _add,
        tooltip: '添加关注',
        child: const Icon(Icons.add),
      ),
      body: ValueListenableBuilder<int>(
        valueListenable: store.listenable,
        builder: (context, _, _) {
          final all = store.records();
          final targets = _targets;
          return Column(
            children: [
              SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    _chip(null, '全部', all.length),
                    for (final kind in FollowKind.values)
                      _chip(
                        kind,
                        kind.label,
                        all.where((t) => t.kind == kind).length,
                      ),
                  ],
                ),
              ),
              Expanded(
                child: targets.isEmpty
                    ? const Center(
                        child: Text('还没有关注\n从女优、系列、标签等 8 类里添加'),
                      )
                    : ListView.builder(
                        itemCount: targets.length,
                        itemBuilder: (context, index) {
                          final target = targets[index];
                          return ListTile(
                            leading: CircleAvatar(
                              child: Text(target.kind.label.characters.first),
                            ),
                            title: Text(target.displayName),
                            subtitle: Text(
                              '${target.kind.label}'
                              '${target.site.isEmpty ? '' : ' · ${target.site}'}'
                              ' · ${_checkedLabel(target)}'
                              '${target.degraded ? ' · 查新暂不可用' : ''}',
                            ),
                            trailing: target.unreadCount > 0
                                ? CircleAvatar(
                                    radius: 11,
                                    backgroundColor: Colors.red,
                                    child: Text(
                                      '${target.unreadCount}',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                      ),
                                    ),
                                  )
                                : const Icon(Icons.chevron_right),
                            onTap: () async {
                              await store.markRead(
                                target.kind,
                                target.targetKey,
                              );
                              if (mounted) setState(() {});
                            },
                            onLongPress: () async {
                              final remove = await showDialog<bool>(
                                context: context,
                                builder: (context) => AlertDialog(
                                  title: Text('取消关注「${target.displayName}」？'),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(context, false),
                                      child: const Text('保留'),
                                    ),
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(context, true),
                                      child: const Text('取消关注'),
                                    ),
                                  ],
                                ),
                              );
                              if (remove == true) {
                                await store.remove(
                                  target.kind,
                                  target.targetKey,
                                );
                                if (mounted) setState(() {});
                              }
                            },
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _chip(FollowKind? kind, String label, int count) {
    final selected = _filter == kind;
    return Padding(
      padding: const EdgeInsets.only(right: 8, top: 8, bottom: 8),
      child: ChoiceChip(
        label: Text('$label（$count）'),
        selected: selected,
        onSelected: (_) => setState(() => _filter = kind),
      ),
    );
  }
}
