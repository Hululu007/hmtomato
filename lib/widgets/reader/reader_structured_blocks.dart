part of 'reader_chapter_layout.dart';

/// EPUB 结构化块（代码块 / 表格）的排版与渲染。
///
/// 同步自上游 2026-12（issue #597 三连修复：preformatted code blocks、
/// tables as scrollable grids、structured block parsing & search）。
/// 上游那份还带了选择高亮与 AI 阅读的接缝，本工程没有那两个模块，
/// 这里只保留排版测量 + 渲染，口径（行切分、块高、readerText 偏移）
/// 与上游一致：正文偏移仍按 [ChapterBlock.readerText] 算，选中/朗读/
/// 搜索的位置不会因为多出代码块或表格而错位。

/// 代码块字体：跟随正文样式，只换等宽族并去掉字距、取消加粗。
TextStyle _codeStyle(ReaderLayoutSpec spec) => spec.bodyStyle.copyWith(
  fontFamily: switch (defaultTargetPlatform) {
    TargetPlatform.iOS || TargetPlatform.macOS => 'Menlo',
    TargetPlatform.windows => 'Consolas',
    _ => 'monospace',
  },
  letterSpacing: 0,
  fontWeight: FontWeight.normal,
);

ReaderContentBlock _measureCode(
  ChapterCodeBlock code, {
  required int index,
  required int start,
  required int legacyStart,
  required double top,
  required ReaderLayoutSpec spec,
}) {
  final span = TextSpan(text: code.text, style: _codeStyle(spec));
  final painter = TextPainter(
    text: span,
    textDirection: TextDirection.ltr,
    textScaler: spec.textScaler,
    locale: const Locale('zh', 'CN'),
  )..layout(
    minWidth: math.max(1, spec.width - 20),
    maxWidth: math.max(1, spec.width - 20),
  );
  try {
    final metrics = painter.computeLineMetrics();
    final lines = <ReaderTextLine>[];
    var cursor = 0;
    for (var i = 0; i < metrics.length; i++) {
      final range = painter.getLineBoundary(TextPosition(offset: cursor));
      var end = range.end;
      // 换行符归上一行，空行与末尾换行也要算进去：分页拼接后要与原文逐字对齐。
      if (end < code.text.length && code.text.codeUnitAt(end) == 10) end++;
      final lineTop = i == 0 ? 0.0 : metrics[i].baseline - metrics[i].ascent;
      final bottom = i + 1 < metrics.length
          ? metrics[i + 1].baseline - metrics[i + 1].ascent
          : painter.height;
      lines.add(ReaderTextLine(cursor, end, lineTop, bottom));
      cursor = end;
    }
    return ReaderContentBlock(
      index: index,
      text: code.text,
      start: start,
      legacyStart: legacyStart,
      top: top,
      height: painter.height + 16,
      span: span,
      align: TextAlign.start,
      lines: List.unmodifiable(lines),
      code: code,
    );
  } finally {
    painter.dispose();
  }
}

/// 单列宽度：至少放得下七个字，另一条底线是版权页那种两列窄表也能看清。
double _tableCellWidth(ReaderLayoutSpec spec, int columns) => math.max(
  spec.textScaler.scale(spec.bodyStyle.fontSize ?? 16) * 7,
  spec.width / columns,
);

List<double> _tableRowHeights(ChapterTableBlock table, ReaderLayoutSpec spec) {
  final columns = table.rows.isEmpty ? 1 : table.rows.first.length;
  final width = _tableCellWidth(spec, columns) - 16;
  return [
    for (var row = 0; row < table.rows.length; row++)
      table.rows[row].fold<double>(0, (height, cell) {
        final painter = TextPainter(
          text: TextSpan(
            text: cell,
            style: spec.bodyStyle.copyWith(
              fontWeight: table.headerRows.contains(row)
                  ? FontWeight.bold
                  : spec.bodyStyle.fontWeight,
            ),
          ),
          textDirection: TextDirection.ltr,
          textScaler: spec.textScaler,
          locale: const Locale('zh', 'CN'),
        )..layout(maxWidth: width);
        final measured = painter.height + 16;
        painter.dispose();
        return math.max(height, measured);
      }),
  ];
}

ReaderContentBlock _measureTable(
  ChapterTableBlock table, {
  required int index,
  required int start,
  required int legacyStart,
  required double top,
  required ReaderLayoutSpec spec,
}) {
  final naturalHeight = _tableRowHeights(
    table,
    spec,
  ).fold<double>(1, (a, b) => a + b);
  // 页高以内按自然高度排；比一页还高的长表压到一页高，表内自己纵向滚动，
  // 不然分页会把一格切成两半。
  // 分页模式：表格独占一页，块高就是整页高，表内自己滚；
  // 滚动模式：按内容自然高度，别在长列表里留一大块空白。
  final height = spec.paged
      ? spec.pageHeight
      : math.min(naturalHeight, spec.pageHeight);
  return ReaderContentBlock(
    index: index,
    text: table.readerText,
    start: start,
    legacyStart: legacyStart,
    top: top,
    height: height,
    span: const TextSpan(),
    align: TextAlign.start,
    lines: [ReaderTextLine(0, table.readerText.length, 0, height)],
    table: table,
  );
}

/// 表格渲染：横向可滚动、纵向按需滚动，表头行加粗。
///
/// 不用 Flutter 的 `Table`：它会给所有列同一宽度，长单元格会把整张表撑出
/// 屏幕且无法横向滚动。这里按 [cellWidth] 定宽 + 双向滚动，窄屏上读完一列
/// 滑下一列，跟上游同一套观感。
class ReaderTableBlock extends StatelessWidget {
  const ReaderTableBlock({
    super.key,
    required this.table,
    required this.spec,
  });

  final ChapterTableBlock table;
  final ReaderLayoutSpec spec;

  @override
  Widget build(BuildContext context) {
    final rows = table.rows;
    if (rows.isEmpty) return const SizedBox.shrink();
    final columns = rows.first.length;
    if (columns == 0) return const SizedBox.shrink();
    final cellWidth = _tableCellWidth(spec, columns);
    final heights = _tableRowHeights(table, spec);
    final totalHeight = heights.fold<double>(0, (a, b) => a + b);
    final maxHeight = math.min(totalHeight, spec.pageHeight);
    final lineColor =
        (spec.bodyStyle.color ?? const Color(0xFF222222)).withValues(
          alpha: 0.18,
        );
    return SizedBox(
      height: maxHeight,
      child: SingleChildScrollView(
        key: const ValueKey('reader-table-vertical'),
        child: SingleChildScrollView(
          key: const ValueKey('reader-table-horizontal'),
          scrollDirection: Axis.horizontal,
          child: Column(
            key: const ValueKey('reader-table-grid'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var row = 0; row < rows.length; row++)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final cell in rows[row])
                      Container(
                        width: cellWidth,
                        height: heights[row],
                        decoration: BoxDecoration(
                          border: Border(
                            top: BorderSide(color: lineColor, width: 0.6),
                            left: BorderSide(color: lineColor, width: 0.6),
                            right: row == rows.length - 1
                                ? BorderSide(color: lineColor, width: 0.6)
                                : BorderSide.none,
                            bottom: BorderSide(color: lineColor, width: 0.6),
                          ),
                          color: table.headerRows.contains(row)
                              ? lineColor.withValues(alpha: 0.06)
                              : null,
                        ),
                        padding: const EdgeInsets.all(8),
                        child: Text(
                          cell,
                          style: spec.bodyStyle.copyWith(
                            fontWeight: table.headerRows.contains(row)
                                ? FontWeight.bold
                                : spec.bodyStyle.fontWeight,
                          ),
                          textScaler: spec.textScaler,
                          textDirection: TextDirection.ltr,
                          locale: const Locale('zh', 'CN'),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
