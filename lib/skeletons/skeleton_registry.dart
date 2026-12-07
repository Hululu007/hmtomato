import '../services/app_skeleton.dart';
import 'grid_dense_skeleton.dart';
import 'hero_wall_skeleton.dart';
import 'home_skeleton.dart';
import 'koreplay_skeleton.dart';
import 'list_feed_skeleton.dart';
import 'magazine_skeleton.dart';
import 'rail_rows_skeleton.dart';

/// 骨架注册表：`AppSkeleton` → 实现类。
///
/// 自带结构（[AppSkeleton.classic]）**不在注册表里**——它由首页 / 分类页
/// 自己的历史代码绘制，页面查表拿到 null 就走原路，一个像素都不动。
///
/// 新增一套骨架：实现 [HomeSkeleton]、加进这个表，再把枚举补一项；页面侧
/// 不用改。
const Map<AppSkeleton, HomeSkeleton> homeSkeletonRegistry = {
  AppSkeleton.heroWall: HeroWallHomeSkeleton(),
  AppSkeleton.railRows: RailRowsHomeSkeleton(),
  AppSkeleton.magazine: MagazineHomeSkeleton(),
  AppSkeleton.listFeed: ListFeedHomeSkeleton(),
  AppSkeleton.koreplay: KoreplayHomeSkeleton(),
  AppSkeleton.gridDense: GridDenseHomeSkeleton(),
};

/// 取当前骨架实现；null = 走自带结构。
HomeSkeleton? homeSkeletonFor(AppSkeleton skeleton) =>
    homeSkeletonRegistry[skeleton];
