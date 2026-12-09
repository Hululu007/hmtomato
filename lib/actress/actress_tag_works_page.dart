import 'package:flutter/material.dart';

import 'actress_adapter_repository.dart' show AppRepository;
import 'actress_library_db.dart' show ActressLibraryDbFallback;
import 'actress_adapter_neon.dart';
import 'actress_tag_code.dart';
import 'actress_tag_filter_sheet.dart';
import 'actress_work_detail_page.dart';

/// 同标签番号列表（2026-12-09 标签关联番号）：详情页点标
/// 签落这里——覆盖层索引里带该标签的番号逐条列出，点条
/// 目按番号开统一作品详情（与演员库点卡同一条路）。
class ActressTagWorksPage extends StatefulWidget {
  const ActressTagWorksPage({
    super.key,
    required this.tag,
    required this.fallback,
    required this.repository,
    this.store,
  });

  final String tag;
  final ActressLibraryDbFallback fallback;
  final AppRepository repository;

  /// 测试注入口；生产走单例覆盖层。
  final ActressTagCodeStore? store;

  @override
  State<ActressTagWorksPage> createState() => _ActressTagWorksPageState();
}

class _ActressTagWorksPageState extends State<ActressTagWorksPage> {
  List<String>? _codes;
  late var _selected = {widget.tag};

  ActressTagCodeStore get _store => widget.store ?? ActressTagCodeStore.shared;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final codes = await _store.codesForTag(widget.tag);
    if (mounted) setState(() => _codes = codes);
  }

  Future<void> _openFilter() async {
    final index = await _store.index();
    if (!mounted) return;
    final picked = await showActressTagFilterSheet(
      context,
      index: index,
      initial: _selected,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selected = picked;
      _codes = index.codesForTags(picked);
    });
  }

  @override
  Widget build(BuildContext context) {
    final codes = _codes;
    return Scaffold(
      appBar: AppBar(
        title: Text('标签：${_selected.join(' + ')}'),
        actions: [
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: '筛选',
            onPressed: _openFilter,
          ),
        ],
      ),
      body: codes == null
          ? const Center(child: CircularProgressIndicator())
          : codes.isEmpty
          ? Center(
              child: Text(
                '暂无关联番号',
                style: TextStyle(color: Neon.textDim, fontSize: 13),
              ),
            )
          : ListView.builder(
              itemCount: codes.length,
              itemBuilder: (context, i) => ListTile(
                title: Text(codes[i]),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ActressWorkDetailPage.byCode(
                      code: codes[i],
                      fallback: widget.fallback,
                      repository: widget.repository,
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
