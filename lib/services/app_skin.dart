import 'package:flutter/material.dart';

/// 皮肤（整套界面风格）——不是「换一个种子色」，而是整套界面跟着换：
/// 配色、卡片圆角与描边、顶栏排版、底栏形态、弹层形状都各走一套参数。
///
/// 两套：
/// - [AppSkin.xianxia] 仙侠·金蓝（默认，历史主题：金 + 深蓝紫 + 浅蓝雾气，
///   细边卡片、居中标题、浮动胶囊底栏）；
/// - [AppSkin.neon] 霓虹·玫青（玫红 + 冰青 + 近黑紫，无描边大圆角卡片、
///   左对齐粗标题、贴底通栏底栏）。
///
/// 所有取值都按 [dark] 分浅色 / 深色两档；墨水屏（纯黑白）不参与皮肤，
/// 皮肤只影响常规外观。
enum AppSkin { xianxia, neon }

/// 偏好键：'app_skin' = 'xianxia' | 'neon'。读不到或非法值退化为仙侠。
const appSkinKey = 'app_skin';

/// 全局皮肤 notifier：设置页写入，MaterialApp / 首页 / 底栏重建。
final ValueNotifier<AppSkin> skinNotifier = ValueNotifier(AppSkin.xianxia);

AppSkin appSkinFromName(String? name) {
  switch (name) {
    case 'neon':
      return AppSkin.neon;
    default:
      return AppSkin.xianxia;
  }
}

String appSkinName(AppSkin skin) =>
    skin == AppSkin.neon ? 'neon' : 'xianxia';

String appSkinLabel(AppSkin skin) =>
    skin == AppSkin.neon ? '霓虹 · 玫青' : '仙侠 · 金蓝';

String appSkinDescription(AppSkin skin) => skin == AppSkin.neon
    ? '玫红与冰青、近黑紫画布，无描边大圆角卡片、左对齐粗标题、贴底通栏底栏'
    : '金与深蓝紫、浅蓝雾气画布，细描边卡片、居中标题、浮动胶囊底栏';

/// 皮肤的形状 / 排版参数。配色在 [AppSkinPalette]，这里只管「长什么样」。
class AppSkinTokens {
  const AppSkinTokens(this.skin);

  final AppSkin skin;

  bool get isNeon => skin == AppSkin.neon;

  /// 卡片圆角：霓虹更圆、仙侠中等。
  double get cardRadius => isNeon ? 22 : 16;

  /// 卡片描边宽度：霓虹靠色阶分层，不要描边。
  double get cardBorderWidth => isNeon ? 0 : 0.6;

  /// 顶栏标题居中：霓虹左对齐（配粗体大字），仙侠居中。
  bool get appBarCentered => !isNeon;

  double get appBarTitleSize => isNeon ? 19 : 17;
  FontWeight get appBarTitleWeight =>
      isNeon ? FontWeight.w700 : FontWeight.w600;
  double get appBarTitleSpacing => isNeon ? -0.4 : -0.2;

  /// 对话框 / 底部弹层圆角。
  double get dialogRadius => isNeon ? 28 : 22;
  double get sheetRadius => isNeon ? 28 : 22;

  /// 列表行内边距：霓虹行更松。
  EdgeInsets get listTilePadding => isNeon
      ? const EdgeInsets.symmetric(horizontal: 18, vertical: 6)
      : const EdgeInsets.symmetric(horizontal: 16, vertical: 2);

  /// 底栏形态：仙侠是左右留白、四角全圆的浮动胶囊；霓虹是贴底通栏、
  /// 只圆上面两个角，顶上一条细线分隔。
  bool get navFloating => !isNeon;
  double get navRadius => isNeon ? 22 : 28;
  EdgeInsets get navPadding => isNeon
      ? EdgeInsets.zero
      : const EdgeInsets.fromLTRB(16, 0, 16, 8);

  /// 底栏选中态的胶囊底色透明度。
  double get navIndicatorAlpha => isNeon ? 0.26 : 0.20;

  /// 主按钮形状：霓虹用胶囊，仙侠用圆角矩形。
  OutlinedBorder get buttonShape =>
      isNeon
      ? const StadiumBorder()
      : RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
}

/// 皮肤调色板。浅色 / 深色两档，取值与对应的 [AppSkinTokens] 配套。
class AppSkinPalette {
  const AppSkinPalette(this.skin, {required this.dark});

  final AppSkin skin;
  final bool dark;

  bool get isNeon => skin == AppSkin.neon;

  /// 主色：浅色下一档、深色下更亮一档。
  Color get accent {
    if (isNeon) {
      return dark ? const Color(0xFFFF3D71) : const Color(0xFFD6316B);
    }
    return dark ? const Color(0xFFD4AF37) : const Color(0xFF9C7C1C);
  }

  /// 浅色下更深一档的主色（文字 / 描边）。
  Color get accentStrong {
    if (isNeon) {
      return dark ? const Color(0xFFFF6B93) : const Color(0xFFA81E52);
    }
    return const Color(0xFF7A5F14);
  }

  /// 深色下的亮主色（霓虹在近黑紫底上用同一支玫红，不再提亮一档，
  /// 否则主色会偏粉、与「玫红 + 冰青」的定位对不上）。
  Color get accentDark {
    if (isNeon) return const Color(0xFFFF3D71);
    return const Color(0xFFD4AF37);
  }

  /// 画布底色（页面大底）。
  Color get canvas {
    if (isNeon) {
      return dark ? const Color(0xFF0D0A16) : const Color(0xFFF4F3F7);
    }
    return dark ? const Color(0xFF1E1D38) : const Color(0xFFEAF2F8);
  }

  /// 卡片 / 弹层表面。
  Color get surface {
    if (isNeon) return dark ? const Color(0xFF171227) : Colors.white;
    return dark ? const Color(0xFF262543) : Colors.white;
  }

  Color get surfaceLowest {
    if (isNeon) return dark ? const Color(0xFF08060F) : Colors.white;
    return dark ? const Color(0xFF14132B) : Colors.white;
  }

  Color get surfaceLow {
    if (isNeon) {
      return dark ? const Color(0xFF120E1F) : const Color(0xFFF7F6FA);
    }
    return dark ? const Color(0xFF1F1E3A) : const Color(0xFFF2F7FB);
  }

  Color get surfaceContainer {
    if (isNeon) {
      return dark ? const Color(0xFF1C1533) : const Color(0xFFEFEDF5);
    }
    return dark ? const Color(0xFF282744) : const Color(0xFFEAF2F8);
  }

  Color get surfaceHigh {
    if (isNeon) {
      return dark ? const Color(0xFF241A3E) : const Color(0xFFE4E1EE);
    }
    return dark ? const Color(0xFF2F2E4E) : const Color(0xFFDCE9F2);
  }

  Color get surfaceHighest {
    if (isNeon) {
      return dark ? const Color(0xFF2C2148) : const Color(0xFFD9D5E6);
    }
    return dark ? const Color(0xFF383759) : const Color(0xFFD2DEEB);
  }

  Color get ink {
    if (isNeon) return dark ? const Color(0xFFF2EEF8) : const Color(0xFF1A1720);
    return dark ? const Color(0xFFF5F1EB) : const Color(0xFF262522);
  }

  Color get muted {
    if (isNeon) return dark ? const Color(0xFFA9A2BC) : const Color(0xFF6A6478);
    return dark ? const Color(0xFFA7A39E) : const Color(0xFF706C66);
  }

  /// 描边 / 分隔线。
  Color get line {
    if (isNeon) return dark ? const Color(0xFF352A52) : const Color(0xFFDDD9E8);
    return dark ? const Color(0xFF3A3860) : const Color(0xFFD8E2EC);
  }

  Color get primaryContainer {
    if (isNeon) {
      return dark ? const Color(0xFF44112A) : const Color(0xFFFFE1EC);
    }
    return dark ? const Color(0xFF3D2F0A) : const Color(0xFFF5E9C8);
  }

  Color get onPrimaryContainer {
    if (isNeon) {
      return dark ? const Color(0xFFFFD9E5) : const Color(0xFF3D0018);
    }
    return dark ? const Color(0xFFFFE9A8) : const Color(0xFF3D2F00);
  }

  /// 辅色：仙侠青绿（灵气），霓虹冰青。
  Color get secondary {
    if (isNeon) {
      return dark ? const Color(0xFF37D9E8) : const Color(0xFF0E8F9E);
    }
    return dark ? const Color(0xFF5BD6A0) : const Color(0xFF1E9E6A);
  }

  Color get secondaryContainer {
    if (isNeon) {
      return dark ? const Color(0xFF06333A) : const Color(0xFFD6F6FA);
    }
    return dark ? const Color(0xFF14382C) : const Color(0xFFDDF3E8);
  }

  Color get onSecondaryContainer {
    if (isNeon) {
      return dark ? const Color(0xFFBDF3FA) : const Color(0xFF00343A);
    }
    return dark ? const Color(0xFFC2F0D8) : const Color(0xFF0A3D28);
  }

  /// 第三色：仙侠天蓝，霓虹紫。
  Color get tertiary {
    if (isNeon) {
      return dark ? const Color(0xFFB18CFF) : const Color(0xFF7A4BD9);
    }
    return dark ? const Color(0xFF7DB3EC) : const Color(0xFF4A90D9);
  }
}
