import 'package:flutter/material.dart';

import '../services/parse_center.dart';

/// 解析源聚合中心：多源聚合、按站路由、健康轮换。
/// 内置条目是路由骨架（填模板后启用），也可导入公开清单 JSON。
class ParseCenterPage extends StatefulWidget {
  const ParseCenterPage({super.key});

  @override
  State<ParseCenterPage> createState() => _ParseCenterPageState();
}

class _ParseCenterPageState extends State<ParseCenterPage> {
  List<ParseCenterSource> _sources = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final sources = await ParseCenterStore.instance.load();
    if (!mounted) return;
    setState(() {
      _sources = sources;
      _loading = false;
    });
  }

  Future<void> _save(List<ParseCenterSource> sources) async {
    await ParseCenterStore.instance.save(sources);
    if (!mounted) return;
    setState(() => _sources = sources);
  }

  Future<void> _edit(int? index) async {
    final existing = index == null ? null : _sources[index];
    final nameController = TextEditingController(text: existing?.name ?? '');
    final templateController = TextEditingController(
      text: existing?.template ?? '',
    );
    final sitesController = TextEditingController(
      text: (existing?.sites ?? const ['*']).join(', '),
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(existing == null ? '添加解析源' : '编辑解析源'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                decoration: const InputDecoration(labelText: '名称'),
              ),
              TextField(
                controller: templateController,
                decoration: const InputDecoration(
                  labelText: '接口模板',
                  hintText: 'https://解析站/?url={url}',
                ),
              ),
              TextField(
                controller: sitesController,
                decoration: const InputDecoration(
                  labelText: '按站路由（逗号分隔，* 通用）',
                  hintText: '*.iqiyi.com, *',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final template = templateController.text.trim();
    final sites = [
      for (final s in sitesController.text.split(','))
        if (s.trim().isNotEmpty) s.trim(),
    ];
    final source = (existing ?? const ParseCenterSource(name: '', template: ''))
        .copyWith(
          name: nameController.text.trim().isEmpty
              ? template
              : nameController.text.trim(),
          template: template,
          sites: sites.isEmpty ? const ['*'] : sites,
          enabled: template.isNotEmpty,
        );
    final next = [..._sources];
    if (index == null) {
      next.add(source);
    } else {
      next[index] = source;
    }
    await _save(next);
  }

  Future<void> _import() async {
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('导入解析源清单'),
        content: TextField(
          controller: controller,
          maxLines: 8,
          decoration: const InputDecoration(
            hintText: '粘贴 JSON 数组：[{"name":"源","template":"https://…/?url={url}","sites":["*"]}]',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final merged = importParseCenterSources(_sources, controller.text.trim());
      await _save(merged);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已导入，现共 ${merged.length} 条')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('清单格式不对，未导入')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    return Scaffold(
      appBar: AppBar(
        title: const Text('解析源聚合'),
        actions: [
          IconButton(
            icon: const Icon(Icons.file_upload_outlined),
            tooltip: '导入清单',
            onPressed: _import,
          ),
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: '添加解析源',
            onPressed: () => _edit(null),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView.builder(
              itemCount: _sources.length,
              itemBuilder: (context, index) {
                final source = _sources[index];
                final cooling = source.inCooldown(nowMs);
                return ListTile(
                  title: Text(source.name),
                  subtitle: Text(
                    [
                      if (source.template.isEmpty) '待填模板' else source.template,
                      '路由 ${source.sites.join(', ')}',
                      '成功 ${source.success} / 失败 ${source.fail}',
                      if (cooling) '冷却中',
                    ].join('\n'),
                  ),
                  isThreeLine: true,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Switch(
                        value: source.enabled && source.template.isNotEmpty,
                        onChanged: source.template.isEmpty
                            ? null
                            : (value) {
                                final next = [..._sources];
                                next[index] = source.copyWith(enabled: value);
                                _save(next);
                              },
                      ),
                      IconButton(
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () => _edit(index),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () {
                          final next = [..._sources]..removeAt(index);
                          _save(next);
                        },
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
