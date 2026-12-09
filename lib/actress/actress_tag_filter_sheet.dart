import 'package:flutter/material.dart';

import 'actress_adapter_neon.dart';
import 'actress_tag_code.dart';

/// 标签筛选面板（2026-12-09 照 ltxlib 筛选面板）：分类/
/// 片商/资源三页签、搜分类、主题/角色/服装/体型/行为/
/// 玩法/其他分组标签带计数、多选 AND、底部清除筛选＋
/// 「显示 N 部」。数据走标签-番号覆盖层索引；片商/资源
/// 页签由调用方供条目（无数据显空态，不编造）。
class TagFilterEntry {
  const TagFilterEntry(this.name, this.count);
  final String name;
  final int count;
}

Future<Set<String>?> showActressTagFilterSheet(
  BuildContext context, {
  required TagCodeIndex index,
  List<TagFilterEntry> makers = const [],
  List<TagFilterEntry> resources = const [],
  Set<String> initial = const {},
}) {
  return showModalBottomSheet<Set<String>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _TagFilterSheet(
      index: index,
      makers: makers,
      resources: resources,
      initial: initial,
    ),
  );
}

class _TagFilterSheet extends StatefulWidget {
  const _TagFilterSheet({
    required this.index,
    required this.makers,
    required this.resources,
    required this.initial,
  });

  final TagCodeIndex index;
  final List<TagFilterEntry> makers;
  final List<TagFilterEntry> resources;
  final Set<String> initial;

  @override
  State<_TagFilterSheet> createState() => _TagFilterSheetState();
}

class _TagFilterSheetState extends State<_TagFilterSheet> {
  var _tab = 0; // 0 分类 1 片商 2 资源
  var _group = '全部';
  var _query = '';
  late final _selected = {...widget.initial};

  List<TagFilterEntry> get _entries => switch (_tab) {
    1 => widget.makers,
    2 => widget.resources,
    _ => [
      for (final (name, count) in widget.index.tagCounts())
        TagFilterEntry(name, count),
    ],
  };

  List<TagFilterEntry> get _visible => [
    for (final e in _entries)
      if ((_query.isEmpty || e.name.contains(_query)) &&
          (_tab != 0 || _group == '全部' || tagFilterGroupOf(e.name) == _group))
        e,
  ];

  int get _matchCount => widget.index.codesForTags(_selected).length;

  Widget _chip(String label, {bool selected = false, VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? Neon.pink : Neon.textFaint,
            width: selected ? 1.4 : 1,
          ),
          color: selected ? Neon.pink.withValues(alpha: 0.12) : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Neon.pink : Neon.textDim,
            fontSize: 13,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      decoration: BoxDecoration(
        color: Neon.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '筛选',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          Row(
            children: [
              for (final (i, label) in ['分类', '片商', '资源'].indexed)
                Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _tab = i),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: _tab == i ? Neon.surfaceHigh : null,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: _tab == i ? Neon.text : Neon.textDim,
                          fontWeight: _tab == i
                              ? FontWeight.w700
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            decoration: const InputDecoration(
              hintText: '搜分类',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(14)),
              ),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _query = v.trim()),
          ),
          if (_tab == 0) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final group in tagFilterGroups)
                  _chip(
                    group,
                    selected: _group == group,
                    onTap: () => setState(() => _group = group),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          Flexible(
            child: visible.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: Text(
                        '暂无标签数据',
                        style: TextStyle(color: Neon.textDim, fontSize: 13),
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final e in visible)
                          _chip(
                            '${e.name}  ${e.count}',
                            selected: _selected.contains(e.name),
                            onTap: () => setState(() {
                              _selected.contains(e.name)
                                  ? _selected.remove(e.name)
                                  : _selected.add(e.name);
                            }),
                          ),
                      ],
                    ),
                  ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              OutlinedButton(
                onPressed: () => setState(_selected.clear),
                child: const Text('清除筛选'),
              ),
              const Spacer(),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(_selected),
                child: Text('显示 $_matchCount 部'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
