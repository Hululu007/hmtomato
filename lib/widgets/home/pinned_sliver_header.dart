import 'package:flutter/material.dart';

import '../series_detail/moyi_detail_theme.dart';

/// 固定区 sliver（2026-12-09 用户令「滑动视频列表分类以上要固定」）：
/// 把定高子件钉在视口顶部，网格从其下方滚过。底色走当前主题
/// dialog 色近实色（随九档主题同色），网格内容不透上来糊字；
/// 顶部分类玻璃条是它自己的 delegate，不走这里。
class PinnedSliverHeader extends StatelessWidget {
  const PinnedSliverHeader({
    super.key,
    required this.extent,
    required this.child,
  });

  final double extent;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (extent <= 0) return const SliverToBoxAdapter();
    return SliverPersistentHeader(
      pinned: true,
      delegate: _PinnedSliverDelegate(extent: extent, child: child),
    );
  }
}

class _PinnedSliverDelegate extends SliverPersistentHeaderDelegate {
  const _PinnedSliverDelegate({required this.extent, required this.child});

  final double extent;
  final Widget child;

  @override
  double get minExtent => extent;

  @override
  double get maxExtent => extent;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return ColoredBox(
      color: moyiSheetFillNow.withValues(alpha: 0.96),
      child: SizedBox(height: extent, child: child),
    );
  }

  @override
  bool shouldRebuild(_PinnedSliverDelegate oldDelegate) =>
      oldDelegate.extent != extent || oldDelegate.child != child;
}
