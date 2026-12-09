import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/app_theme.dart';
import 'package:fqapp/widgets/series_detail/moyi_detail_theme.dart';
import 'package:fqapp/widgets/xp/xp_dialog.dart';
import 'package:fqapp/widgets/home/home_tab_bar.dart';
import 'package:fqapp/widgets/xp/xp_window_kit.dart';
import 'package:fqapp/actress/actress_adapter_neon.dart';
import 'package:fqapp/actress/actress_av_style.dart';
import 'package:fqapp/services/audio_page_theme.dart';
import 'package:fqapp/widgets/home/home_moyi_style.dart';

double _contrast(Color a, Color b) {
  double lum(Color c) {
    double f(double v) => v <= 0.03928
        ? v / 12.92
        : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
  }

  final x = lum(a), y = lum(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  tearDown(() => backgroundNotifier.value = const AppBackground(id: 'default'));

  test('紫红/中国红可解码持久化 id 且带整套色板', () {
    for (final id in [
      'magenta',
      'china_red',
      'full_red',
      'deep_sea',
      'jade',
      'gilt_black',
      'sakura',
      'rainbow',
      'iridescent',
    ]) {
      final bg = AppBackground.decode(id, null);
      expect(bg.id, id);
      expect(bg.palette, isNotNull);
      expect(bg.presetColor, bg.palette!.canvas);
    }
  });

  test('两主题字体对比度达 WCAG AA（最亮底上也算）', () {
    for (final preset in backgroundPresets.where((p) => p.palette != null)) {
      final pal = preset.palette!;
      for (final bg in [
        pal.canvas,
        pal.gradientTop,
        pal.dialog,
        pal.surface,
        ...?pal.gradientColors,
      ]) {
        expect(
          _contrast(pal.ink, bg),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.name} ink on $bg',
        );
        expect(
          _contrast(pal.muted, bg),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.name} muted on $bg',
        );
        expect(
          _contrast(pal.accent, bg),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.name} accent on $bg',
        );
      }
      expect(_contrast(pal.onAccent, pal.accent), greaterThanOrEqualTo(4.5));
    }
  });

  test('浅色外观选红主题也整套深色字面，弹窗/菜单/弹层跟色', () {
    for (final id in [
      'magenta',
      'china_red',
      'full_red',
      'deep_sea',
      'jade',
      'gilt_black',
      'rainbow',
    ]) {
      final bg = AppBackground.decode(id, null);
      final theme = AppTheme.createTheme(Brightness.light, background: bg);
      final pal = bg.palette!;
      expect(theme.colorScheme.brightness, Brightness.dark);
      expect(theme.scaffoldBackgroundColor, pal.canvas);
      expect(theme.colorScheme.onSurface, pal.ink);
      expect(theme.colorScheme.onSurfaceVariant, pal.muted);
      expect(theme.dialogTheme.backgroundColor, pal.dialog);
      expect(theme.bottomSheetTheme.backgroundColor, pal.dialog);
      expect(theme.bottomSheetTheme.modalBackgroundColor, pal.dialog);
      expect(theme.popupMenuTheme.color, pal.dialog);
      expect(theme.snackBarTheme.backgroundColor, pal.dialog);
      expect(theme.cardTheme.color, pal.surface);
    }
  });

  test('樱花粉浅色字面深字可读', () {
    final bg = AppBackground.decode('sakura', null);
    final theme = AppTheme.createTheme(Brightness.dark, background: bg);
    expect(theme.colorScheme.brightness, Brightness.light);
    expect(theme.colorScheme.onSurface, const Color(0xFF4A1226));
    expect(theme.dialogTheme.backgroundColor, bg.palette!.dialog);
  });

  test('默认主题不被色板污染', () {
    final theme = AppTheme.createTheme(Brightness.dark);
    expect(theme.dialogTheme.backgroundColor, isNot(const Color(0xFF8A1206)));
    expect(activeBackgroundPalette(), isNull);
    expect(moyiSheetFillNow, moyiSheetFill);
    expect(XpPalette.beige, const Color(0xFFECE9D8));
  });

  testWidgets('XP 弹窗与页面渐变跟着红主题走', (tester) async {
    backgroundNotifier.value = AppBackground.decode('china_red', null);
    final pal = activeBackgroundPalette()!;
    expect(XpPalette.beige, pal.dialog);
    expect(XpPalette.ink, pal.ink);
    expect(moyiSheetFillNow, pal.dialog);
    await tester.pumpWidget(
      MaterialApp(
        home: MoyiPageBackground(
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => const XpAlertDialog(
                  title: Text('提示'),
                  content: Text('正文看得见'),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    final deco =
        tester.widget<DecoratedBox>(find.byType(DecoratedBox).first).decoration
            as BoxDecoration;
    expect((deco.gradient! as LinearGradient).colors.first, pal.gradientTop);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('正文看得见'), findsOneWidget);
    final style = DefaultTextStyle.of(tester.element(find.text('正文看得见'))).style;
    expect(style.color, pal.ink);
  });

  testWidgets('顶部分类导航玻璃拟态随红主题同色', (tester) async {
    backgroundNotifier.value = AppBackground.decode('magenta', null);
    final pal = activeBackgroundPalette()!;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.createTheme(
          Brightness.dark,
          background: backgroundNotifier.value,
        ),
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: HomeTabBarDelegate(
                  selectedIndex: 0,
                  onSelect: (_) {},
                  dark: true,
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 600)),
            ],
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsWidgets);
    expect(find.text('推荐'), findsOneWidget);
    final deco = tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .map((w) => w.decoration)
        .whereType<BoxDecoration>()
        .firstWhere((d) => d.gradient != null);
    final colors = (deco.gradient! as LinearGradient).colors;
    expect(colors.first.r, closeTo(pal.dialog.r, 0.01));
    expect(colors.first.a, closeTo(0.62, 0.01));
  });

  testWidgets('七彩琉璃流光动画可关', (tester) async {
    backgroundNotifier.value = AppBackground.decode('iridescent', null);
    backgroundAnimationNotifier.value = true;
    await tester.pumpWidget(
      const MaterialApp(home: MoyiPageBackground(child: Text('琉璃'))),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('琉璃'), findsOneWidget);
    expect(tester.hasRunningAnimations, isTrue);
    backgroundAnimationNotifier.value = false;
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    backgroundAnimationNotifier.value = true;
  });

  test('九档逐档：中央令牌全随色板（卡/按钮/占位/导航/胶囊/二级页）', () {
    for (final preset in backgroundPresets.where((p) => p.palette != null)) {
      backgroundNotifier.value = AppBackground(id: preset.id);
      final pal = preset.palette!;
      // moyi 令牌（我的页卡/弹窗/胶囊选中/占位/底栏）
      expect(moyiSheetFillNow, pal.dialog, reason: preset.name);
      expect(moyiSheetFill, pal.dialog, reason: preset.name);
      expect(moyiInkNow, pal.ink, reason: preset.name);
      expect(moyiMutedNow, pal.muted, reason: preset.name);
      expect(moyiOnAccentNow, pal.onAccent, reason: preset.name);
      expect(moyiPink, pal.accent, reason: preset.name);
      expect(moyiPurple, pal.selected, reason: preset.name);
      expect(moyiCyan, pal.selected, reason: preset.name);
      expect(moyiGold, pal.accent, reason: preset.name);
      expect(
        moyiPageGradient.colors,
        pal.pageGradient.colors,
        reason: preset.name,
      );
      expect(moyiSelectedGradient.colors, [
        pal.selected,
        pal.accent,
      ], reason: preset.name);
      expect(moyiPrimaryGradient.colors, [
        pal.accent,
        pal.selected,
      ], reason: preset.name);
      // Neon 令牌（数据库管理/女优库二级页）
      expect(Neon.bg, pal.canvas, reason: preset.name);
      expect(Neon.surface, pal.surface, reason: preset.name);
      expect(Neon.surfaceHigh, pal.surfaceHigh, reason: preset.name);
      expect(Neon.text, pal.ink, reason: preset.name);
      expect(Neon.textDim, pal.muted, reason: preset.name);
      expect(
        Neon.pageGradient.colors,
        pal.pageGradient.colors,
        reason: preset.name,
      );
      // AvStyle（演员库）
      expect(AvStyle.bg, pal.dialog, reason: preset.name);
      expect(AvStyle.text, pal.ink, reason: preset.name);
      expect(AvStyle.accent, pal.accent, reason: preset.name);
      // XP 弹窗/按钮（插件市场安装钮）
      expect(XpPalette.beige, pal.dialog, reason: preset.name);
      expect(XpPalette.ink, pal.ink, reason: preset.name);
      // 首页 MoyiStyle（品牌头像/段头）
      expect(MoyiStyle.pink, pal.accent, reason: preset.name);
      expect(MoyiStyle.purple, pal.selected, reason: preset.name);
      expect(MoyiStyle.cyan, pal.selected, reason: preset.name);
      // 听书页
      final audio = AudioPageTheme.fromActivePalette()!;
      expect(audio.canvas, pal.canvas, reason: preset.name);
      expect(audio.ink, pal.ink, reason: preset.name);
      // 对比度：ink/muted/accent 压卡面与弹窗均 AA
      for (final bg in [pal.surface, pal.surfaceHigh, pal.dialog]) {
        expect(
          _contrast(pal.ink, bg),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.name} ink',
        );
        expect(
          _contrast(pal.muted, bg),
          greaterThanOrEqualTo(4.5),
          reason: '${preset.name} muted',
        );
      }
      expect(
        _contrast(pal.onAccent, pal.selected),
        greaterThanOrEqualTo(3.0),
        reason: '${preset.name} 选中胶囊字',
      );
    }
  });

  test('默认档令牌保持原深紫口径不被污染', () {
    backgroundNotifier.value = const AppBackground(id: 'default');
    expect(moyiSheetFill, const Color(0xFF1A0F3C));
    expect(moyiPink, const Color(0xFFEC4899));
    expect(Neon.bg, const Color(0xFF120B20));
    expect(AudioPageTheme.fromActivePalette(), isNull);
  });
}
