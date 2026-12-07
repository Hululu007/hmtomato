import 'package:flutter/foundation.dart';

/// 界面骨架（skeleton）：同一个 App，多套完全不同的页面结构，可在
/// 「我的 → 设置 → 外观 → 界面骨架」里随时切换。
///
/// 与「主题风格（皮肤）」正交，两者互不影响：
/// - 皮肤（[AppSkin]）管**长相**：配色、圆角、描边、按钮形状；
/// - 骨架（本枚举）管**结构**：顶栏长什么样、内容怎么排、底栏是什么形态。
///
/// 已有的三套：
/// - [AppSkeleton.classic]：自带结构（历史界面，默认）。这一套走各页原有
///   代码，**一个像素都不动**；
/// - [AppSkeleton.heroWall]：大图流结构 —— 顶部文字分类条 + 图标动作行 +
///   整幅大横幅轮播 + 分类胶囊 + 三列海报墙 + 右下浮动胶囊；
/// - [AppSkeleton.railRows]：泳道流结构 —— 分类条 + 大横幅 + 一条条横滑泳道；
/// - [AppSkeleton.magazine]：杂志墙结构 —— 大字刊头 + 头条大卡 + 双列错落墙；
/// - [AppSkeleton.listFeed]：竖列清单结构 —— 一行一条，左大图右信息，
///   扫读最快，适合找具体的某一部；
/// - [AppSkeleton.gridDense]：密排宫格结构 —— 焦点横条 + 5 列密集海报，
///   一屏塞满，适合先扫一批再挑。
///
/// 新增一套骨架的步骤：这里加一个枚举值、在 `lib/skeletons/` 里实现
/// 对应的骨架类并注册进注册表，页面侧不用改。
enum AppSkeleton {
  classic,
  heroWall,
  railRows,
  magazine,
  listFeed,
  koreplay,
  gridDense;

  /// 这一套是否由页面自己原有代码绘制（自带结构）。
  bool get isBuiltin => this == AppSkeleton.classic;
}

/// 偏好键：'classic' | 'heroWall' | 'listFeed'。读不到或非法值退化为自带结构。
const appSkeletonKey = 'app_skeleton';

/// 全局骨架 notifier：设置页写入，首页 / 底栏按它重建。
final ValueNotifier<AppSkeleton> skeletonNotifier = ValueNotifier(
  AppSkeleton.classic,
);

AppSkeleton appSkeletonFromName(String? name) {
  switch (name) {
    case 'heroWall':
      return AppSkeleton.heroWall;
    case 'railRows':
      return AppSkeleton.railRows;
    case 'magazine':
      return AppSkeleton.magazine;
    case 'listFeed':
      return AppSkeleton.listFeed;
    case 'koreplay':
      return AppSkeleton.koreplay;
    case 'gridDense':
      return AppSkeleton.gridDense;
    default:
      return AppSkeleton.classic;
  }
}

String appSkeletonName(AppSkeleton skeleton) => switch (skeleton) {
  AppSkeleton.heroWall => 'heroWall',
  AppSkeleton.railRows => 'railRows',
  AppSkeleton.magazine => 'magazine',
  AppSkeleton.listFeed => 'listFeed',
  AppSkeleton.koreplay => 'koreplay',
  AppSkeleton.gridDense => 'gridDense',
  AppSkeleton.classic => 'classic',
};

String appSkeletonLabel(AppSkeleton skeleton) => switch (skeleton) {
  AppSkeleton.heroWall => '大图流',
  AppSkeleton.railRows => '泳道流',
  AppSkeleton.magazine => '杂志墙',
  AppSkeleton.listFeed => '竖列清单',
  AppSkeleton.koreplay => 'Koreplay 大卡片',
  AppSkeleton.gridDense => '密排宫格',
  AppSkeleton.classic => '自带结构',
};

String appSkeletonDescription(AppSkeleton skeleton) => switch (skeleton) {
  AppSkeleton.railRows => '分类条 + 大横幅 + 一条条横滑泳道，按类型自动分组，横向翻',
  AppSkeleton.magazine => '大字刊头 + 头条大卡 + 双列错落长图，有主次的排版',
  AppSkeleton.heroWall =>
    '整幅大横幅 → 分类胶囊 → 三列海报墙，顶栏走文字分类条，底栏只留图标',
  AppSkeleton.listFeed => '一行一条：左边大封面、右边标题与标签，扫读最快',
  AppSkeleton.koreplay =>
    '大标题 + 分类胶囊 + 双列大卡：圆角 20、留白多、标题两行，一屏信息量最少',
  AppSkeleton.gridDense =>
    '顶栏 + 焦点横条 + 5 列密集海报墙：一屏二三十部，扫一眼就能挑',
  AppSkeleton.classic => '历史界面：品牌行 + 分类条 + 卡片网格（原样不动）',
};

/// 当前是否启用了非自带骨架。底栏 / 页面用它决定走哪套结构。
bool get skeletonUsesCustomLayout =>
    skeletonNotifier.value != AppSkeleton.classic;
