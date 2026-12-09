import 'package:flutter/material.dart';

import '../services/parse_fallback.dart';

/// 解析源管理：用户自加接口模板（`https://<解析站>/?url={url}`），
/// 取流失败时按健康度轮换兜底。不内置任何解析源。
class ParseFallbackPage extends StatefulWidget {
  const ParseFallbackPage({super.key});

  @override
  State<ParseFallbackPage> createState() => _ParseFallbackPageState();
}

class _ParseFallbackPageState extends State<ParseFallbackPage> {
  List<ParseSource> _sources = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final sources = await ParseFallbackStore.instance.load();
    if (!mounted) return;
    setState(() {
      _sources = sources;
      _loading = false;
    });
  }

  Future<void> _save(List<ParseSource> sources) async {
    await ParseFallbackStore.instance.save(sources);
    if (!mounted) return;
    setState(() => _sources = sources);
  }

  Future<void> _add() async {
    final nameController = TextEditingController();
    final templateController = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('添加解析源'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              decoration: const InputDecoration(labelText: '名称（可空）'),
            ),
            TextField(
              controller: templateController,
              decoration: const InputDecoration(
                labelText: '接口模板',
                hintText: 'https://解析站/?url={url}',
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
            child: const Text('添加'),
          ),
        ],
      ),
    );
    final template = templateController.text.trim();
    if (ok != true || template.isEmpty) return;
    final name = nameController.text.trim();
    await _save([
      ..._sources.where((s) => s.template != template),
      ParseSource(name: name.isEmpty ? template : name, template: template),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('解析兜底源')),
      floatingActionButton: FloatingActionButton(
        onPressed: _add,
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _sources.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      '还没有解析源。点右下角添加接口模板'
                      '（https://解析站/?url={url}），取流失败时'
                      '按健康度轮换兜底嗅探直链。',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: _sources.length,
                  itemBuilder: (context, index) {
                    final source = _sources[index];
                    return ListTile(
                      title: Text(source.name),
                      subtitle: Text(
                        '${source.template}\n成功 ${source.success} · 失败 ${source.fail}',
                      ),
                      isThreeLine: true,
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _save([
                          for (final s in _sources)
                            if (s.template != source.template) s,
                        ]),
                      ),
                    );
                  },
                ),
    );
  }
}
