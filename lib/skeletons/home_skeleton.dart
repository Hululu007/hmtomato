import 'package:flutter/widgets.dart';

import '../models/media_item.dart';
import '../services/app_skeleton.dart';

/// 一套骨架要画首页时，由页面交给它的全部输入。
///
/// 页面只负责取数与路由，骨架只负责「长成什么样」——所以新增骨架不需要
/// 碰首页那两千行，也不会有第二套取数逻辑。
class HomeSkeletonData {
  const HomeSkeletonData({
    required this.items,
    required this.categories,
    required this.categoryIndex,
    required this.loading,
    required this.loadingMore,
    required this.hasMore,
    required this.error,
    required this.onRefresh,
    required this.onLoadMore,
    required this.onSelectCategory,
    required this.onOpenItem,
    required this.onOpenSearch,
    required this.onOpenCategoryPage,
    required this.onOpenRanks,
  });

  /// 当前分类下可见的条目（已按 kind 过滤，与自带结构同一份数据）。
  final List<MediaItem> items;

  /// 分类标签（推荐 / 小说 / 短剧 / 影视 / 漫剧 / 漫画 / 听书 …）。
  final List<String> categories;

  final int categoryIndex;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;

  /// 首屏失败文案；为空表示没有错误。
  final String? error;

  final Future<void> Function() onRefresh;
  final VoidCallback onLoadMore;
  final ValueChanged<int> onSelectCategory;
  final ValueChanged<MediaItem> onOpenItem;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenCategoryPage;
  final VoidCallback onOpenRanks;

  String get categoryLabel =>
      categoryIndex >= 0 && categoryIndex < categories.length
      ? categories[categoryIndex]
      : '';
}

/// 一套界面骨架。
abstract class HomeSkeleton {
  const HomeSkeleton();

  AppSkeleton get id;

  Widget build(BuildContext context, HomeSkeletonData data);
}
