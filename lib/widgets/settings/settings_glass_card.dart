import 'package:flutter/material.dart';

/// 设置分类玻璃卡片（2026-12-12 用户令：设置分类不用列表显示，
/// 按照两排玻璃，颜色照参考图）。
///
/// 版式照参考图（服务中心）：两列大圆角卡，马卡龙渐变底＋白色小
/// 气泡点纹，左上彩色圆形图标（带高光点），分类名粗黑＋一行灰色
/// 说明。卡片恒为浅色马卡龙底＋深色文字，深色主题下同样可读，
/// 不随全壳主题换色。
class SettingsGlassPalette {
  final Color gradientStart;
  final Color gradientEnd;
  final Color iconColor;

  const SettingsGlassPalette({
    required this.gradientStart,
    required this.gradientEnd,
    required this.iconColor,
  });
}

/// 马卡龙渐变轮换表，色感照参考图：蓝粉 / 绿蓝 / 紫绿 / 黄青 /
/// 粉紫 / 青绿。图标色与卡片渐变协调。
const List<SettingsGlassPalette> settingsGlassPalettes = [
  SettingsGlassPalette(
    gradientStart: Color(0xFFCDE7F5),
    gradientEnd: Color(0xFFF6C9DD),
    iconColor: Color(0xFF5B9BD5),
  ),
  SettingsGlassPalette(
    gradientStart: Color(0xFFD9EBC0),
    gradientEnd: Color(0xFFBFE3F2),
    iconColor: Color(0xFF7BAE4F),
  ),
  SettingsGlassPalette(
    gradientStart: Color(0xFFE3D4F2),
    gradientEnd: Color(0xFFC4ECD9),
    iconColor: Color(0xFF8E6CC8),
  ),
  SettingsGlassPalette(
    gradientStart: Color(0xFFF7E3B8),
    gradientEnd: Color(0xFFB9E8E0),
    iconColor: Color(0xFFD98E4A),
  ),
  SettingsGlassPalette(
    gradientStart: Color(0xFFF6C9DD),
    gradientEnd: Color(0xFFDCCBF2),
    iconColor: Color(0xFFD96A9B),
  ),
  SettingsGlassPalette(
    gradientStart: Color(0xFFBFE8DD),
    gradientEnd: Color(0xFFE4F0BE),
    iconColor: Color(0xFF3FA88C),
  ),
];

SettingsGlassPalette settingsGlassPaletteAt(int index) =>
    settingsGlassPalettes[index % settingsGlassPalettes.length];

class SettingsGlassCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final SettingsGlassPalette palette;
  final VoidCallback onTap;

  const SettingsGlassCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [palette.gradientStart, palette.gradientEnd],
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.08),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Stack(
              children: [
                const Positioned.fill(
                  child: CustomPaint(painter: _BubbleDotsPainter()),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 14, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _GlassIconBadge(icon: icon, color: palette.iconColor),
                      const Spacer(),
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF1F2430),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.25,
                          color: Color(0xFF6B7280),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 左上彩色圆形图标：实色圆＋白图标＋左上高光点，照参考图。
class _GlassIconBadge extends StatelessWidget {
  final IconData icon;
  final Color color;

  const _GlassIconBadge({required this.icon, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        border: Border.all(color: Colors.white, width: 1.6),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.35),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Stack(
        children: [
          Center(child: Icon(icon, size: 22, color: Colors.white)),
          Positioned(
            left: 9,
            top: 7,
            child: Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.75),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 白色小气泡点纹：偏右上散布，位置固定不随机，照参考图点感。
class _BubbleDotsPainter extends CustomPainter {
  const _BubbleDotsPainter();

  static const _dots = <(double, double, double)>[
    // (x 比例, y 比例, 半径)
    (0.52, 0.16, 3.2),
    (0.63, 0.10, 2.2),
    (0.72, 0.22, 4.0),
    (0.84, 0.13, 2.6),
    (0.92, 0.28, 3.4),
    (0.58, 0.34, 2.0),
    (0.79, 0.40, 2.4),
    (0.90, 0.48, 1.8),
    (0.68, 0.52, 1.6),
    (0.45, 0.08, 1.8),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white.withValues(alpha: 0.45);
    for (final (x, y, r) in _dots) {
      canvas.drawCircle(Offset(size.width * x, size.height * y), r, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
