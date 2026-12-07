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
    required this.onOpenSourcePicker,
    this.sourceLabel = '',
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

  /// 打开「当前这一区」的站点列表（2026-12-07 用户令：上一版换了骨架
  /// 之后首页再没有切源入口，点哪儿都弹不出站点列表）。
  ///
  /// 判定落在页面侧：影视走影视站表、短剧走短剧站表、小说/听书/漫画
  /// 走各自阅读区源表——骨架不必知道分区规则，只负责把这个动作画出来。
  final VoidCallback onOpenSourcePicker;

  /// 当前这一区正在用的站名（进动作行/站点条，空则不显示名字）。
  final String sourceLabel;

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
