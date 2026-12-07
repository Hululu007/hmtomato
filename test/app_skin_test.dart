import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/services/app_skin.dart';
import 'package:fqapp/services/app_theme.dart';
import 'package:fqapp/widgets/home/home_design.dart';

/// 皮肤层的护栏：两套不是「换个种子色」，而是配色 + 卡片形状 + 顶栏排版 +
/// 底栏形态各不相同；同时仙侠（默认）这一档必须与历史取值逐项相同，
/// 不能让「加了第二套皮肤」把老用户的界面改了。
void main() {
  tearDown(() {
    skinNotifier.value = AppSkin.xianxia;
  });

  test('仙侠档与历史取值逐项相同（默认皮肤不改观感）', () {
    final light = AppTheme.createTheme(Brightness.light);
    final dark = AppTheme.createTheme(Brightness.dark);

    expect(light.colorScheme.primary, const Color(0xFF9C7C1C));
    expect(dark.colorScheme.primary, const Color(0xFFD4AF37));
    expect(light.scaffoldBackgroundColor, const Color(0xFFEAF2F8));
    expect(dark.scaffoldBackgroundColor, const Color(0xFF1E1D38));
    expect(dark.colorScheme.surface, const Color(0xFF262543));

    expect(light.appBarTheme.centerTitle, isTrue);
    expect(light.appBarTheme.titleTextStyle?.fontSize, 17);
    expect(light.appBarTheme.titleTextStyle?.fontWeight, FontWeight.w600);

    final cardShape = light.cardTheme.shape as RoundedRectangleBorder;
    expect(cardShape.borderRadius, BorderRadius.circular(16));
    expect(cardShape.side.width, 0.6);
  });

  test('霓虹档：主色 / 画布 / 卡片 / 顶栏 / 底栏形态都换了一套', () {
    final light = AppTheme.createTheme(Brightness.light, skin: AppSkin.neon);
    final dark = AppTheme.createTheme(Brightness.dark, skin: AppSkin.neon);

    expect(light.colorScheme.primary, const Color(0xFFD6316B));
    expect(dark.colorScheme.primary, const Color(0xFFFF3D71));
    expect(light.scaffoldBackgroundColor, const Color(0xFFF4F3F7));
    expect(dark.scaffoldBackgroundColor, const Color(0xFF0D0A16));
    expect(dark.colorScheme.surface, const Color(0xFF171227));

    // 顶栏：左对齐 + 更大更粗的标题（仙侠是居中 17/w600）。
    expect(light.appBarTheme.centerTitle, isFalse);
    expect(light.appBarTheme.titleTextStyle?.fontSize, 19);
    expect(light.appBarTheme.titleTextStyle?.fontWeight, FontWeight.w700);

    // 卡片：更圆、无描边（仙侠 16 圆角 + 0.6 描边）。
    final cardShape = light.cardTheme.shape as RoundedRectangleBorder;
    expect(cardShape.borderRadius, BorderRadius.circular(22));
    expect(cardShape.side.width, 0);

    // 底栏：贴底通栏、只圆上两角（仙侠浮动胶囊 28）。
    final tokens = AppSkinTokens(AppSkin.neon);
    expect(tokens.navFloating, isFalse);
    expect(tokens.navRadius, 22);
    expect(tokens.navPadding, EdgeInsets.zero);
    expect(AppSkinTokens(AppSkin.xianxia).navFloating, isTrue);
  });

  test('HomePalette 跟着皮肤走（画布 / 卡片 / 线色）', () {
    skinNotifier.value = AppSkin.xianxia;
    expect(HomePalette(true).canvas, const Color(0xFF1E1D38));
    expect(HomePalette(true).surface, const Color(0xFF262543));
    expect(HomePalette(true).line, const Color(0xFF3A3860));
    expect(HomePalette(false).canvas, const Color(0xFFEAF2F8));

    skinNotifier.value = AppSkin.neon;
    expect(HomePalette(true).canvas, const Color(0xFF0D0A16));
    expect(HomePalette(true).surface, const Color(0xFF171227));
    expect(HomePalette(true).line, const Color(0xFF352A52));
    expect(HomePalette(false).canvas, const Color(0xFFF4F3F7));
    expect(HomePalette(false).surface, Colors.white);
  });

  test('墨水屏不参与皮肤：两套都退化为纯黑白', () {
    for (final skin in AppSkin.values) {
      final theme = AppTheme.createTheme(
        Brightness.light,
        einkMode: true,
        skin: skin,
      );
      expect(theme.colorScheme.surface, Colors.white);
      expect(theme.colorScheme.onSurface, Colors.black);
      expect(theme.appBarTheme.centerTitle, isTrue);
    }
  });

  test('皮肤偏好名往返与非法值回退', () {
    expect(appSkinFromName('neon'), AppSkin.neon);
    expect(appSkinFromName('xianxia'), AppSkin.xianxia);
    expect(appSkinFromName(null), AppSkin.xianxia);
    expect(appSkinFromName('乱写'), AppSkin.xianxia);
    expect(appSkinName(AppSkin.neon), 'neon');
    expect(appSkinName(AppSkin.xianxia), 'xianxia');
  });
}
