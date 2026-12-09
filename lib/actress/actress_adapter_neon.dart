// 适配层：女优库模块在魔蚁侧依赖的 Neon 配色（原 lib/neon/neon_ui.dart
// 的 Neon 常量子集）。魔蚁 neon_ui.dart 整文件 1194 行，还依赖
// lucide_icons_flutter 与 AppThemeConfig——修仙版没有这两样，
// 女优库实际只用 Neon 的 9 个颜色/渐变（见下），本文件只搬这 9 个，
// 不搬 NeonPill / NeonAppBar / NeonCapsuleBar / NeonPoster 等组件
// （actress_neon.dart 里用到的组件都是它自己定义的 ActressNeonPill
// 与 actressNeonAppBar / actressNeonCardDecoration，不依赖 neon_ui
// 的组件；注释里提到的“形制照 NeonCapsuleBar”只是尺寸口径）。
//
// 色值与魔蚁 v42 一字不差（底 #120B20、卡面 #191029、
// 卡面高亮 #22143A、紫 #B14BFF、紫罗兰 #7B4BFF、粉 #FF4FA3、
// 青 #33E1FF、字白、次字 #B4A5CE）。

import 'package:flutter/material.dart';

import '../services/app_theme.dart';

class Neon {
  Neon._();

  static Color get bg =>
      activeBackgroundPalette()?.canvas ?? const Color(0xFF120B20);
  static Color get bgDeep =>
      activeBackgroundPalette()?.gradientBottom ?? const Color(0xFF0B0617);
  static Color get surface =>
      activeBackgroundPalette()?.surface ?? const Color(0xFF191029);
  static Color get surfaceHigh =>
      activeBackgroundPalette()?.surfaceHigh ?? const Color(0xFF22143A);
  static Color get surfaceGlass =>
      activeBackgroundPalette()?.dialog ?? const Color(0xFF1B1030);

  static Color get purple =>
      activeBackgroundPalette()?.selected ?? const Color(0xFFB14BFF);
  static Color get violet =>
      activeBackgroundPalette()?.selected ?? const Color(0xFF7B4BFF);
  static Color get pink =>
      activeBackgroundPalette()?.accent ?? const Color(0xFFFF4FA3);
  static Color get magenta =>
      activeBackgroundPalette()?.accent ?? const Color(0xFFA021A8);
  static Color get cyan =>
      activeBackgroundPalette()?.selected ?? const Color(0xFF33E1FF);
  static Color get blue =>
      activeBackgroundPalette()?.accent ?? const Color(0xFF5B8CFF);
  static Color get teal =>
      activeBackgroundPalette()?.selected ?? const Color(0xFF10A9CD);

  static Color get text =>
      activeBackgroundPalette()?.ink ?? const Color(0xFFFFFFFF);
  static Color get textDim =>
      activeBackgroundPalette()?.muted ?? const Color(0xFFB4A5CE);
  static Color get textFaint => activeBackgroundPalette() == null
      ? const Color(0xFF7E6E9C)
      : activeBackgroundPalette()!.muted.withValues(alpha: 0.75);

  static LinearGradient get edgeGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [purple, cyan],
  );
  static LinearGradient get hotGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [pink, violet],
  );
  static LinearGradient get cyanGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [cyan, blue],
  );
  static LinearGradient get pageGradient =>
      activeBackgroundPalette()?.pageGradient ??
      const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: [0, .45, 1],
        colors: [Color(0xFF1B0F32), Color(0xFF100A1E), Color(0xFF141622)],
      );

  static Color glow(Color color, double alpha) =>
      color.withValues(alpha: alpha);

  static BoxShadow bloom(Color color, {double blur = 22, double spread = 0}) =>
      BoxShadow(
        color: glow(color, .45),
        blurRadius: blur,
        spreadRadius: spread,
      );

  static TextStyle get titleStyle => TextStyle(
    fontSize: 20,
    fontWeight: FontWeight.w800,
    color: text,
    height: 1.1,
  );
  static TextStyle get brandStyle => TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w700,
    color: textDim,
    letterSpacing: 2,
  );
}
