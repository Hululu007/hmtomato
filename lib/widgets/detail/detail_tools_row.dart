/// 详情页工具行（12.79 批5）：分享 / 复制 / 刷新 / 页面净化开关。
///
/// 只负责摆按钮与调回调：分享、复制、刷新由调用方实现（详情页用
/// share_plus / Clipboard / 详情重载）；净化开关直连
/// [PagePurifyPreferences] 总开关。全 App 文案是中文，不做多语言。
library;

import 'package:flutter/material.dart';

/// 详情工具行：四个效率动作平铺一行。
///
/// [shareText]/[copyText] 为空时对应按钮不可点；[onRefresh] 在刷新
/// 进行中由调用方用 [refreshing] 置灰，避免重复点。
class DetailToolsRow extends StatelessWidget {
  const DetailToolsRow({
    super.key,
    required this.shareText,
    required this.copyText,
    required this.onShare,
    required this.onCopy,
    required this.onRefresh,
    this.refreshing = false,
    required this.purifyEnabled,
    required this.onPurifyChanged,
  });

  final String shareText;
  final String copyText;
  final VoidCallback onShare;
  final VoidCallback onCopy;
  final VoidCallback onRefresh;
  final bool refreshing;
  final bool purifyEnabled;
  final ValueChanged<bool> onPurifyChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('detail-tools-row'),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        children: [
          _ToolButton(
            key: const ValueKey('detail-tools-share'),
            icon: Icons.share_outlined,
            label: '分享',
            enabled: shareText.isNotEmpty,
            onPressed: onShare,
          ),
          _ToolButton(
            key: const ValueKey('detail-tools-copy'),
            icon: Icons.link_outlined,
            label: '复制',
            enabled: copyText.isNotEmpty,
            onPressed: onCopy,
          ),
          _ToolButton(
            key: const ValueKey('detail-tools-refresh'),
            icon: Icons.refresh_outlined,
            label: '刷新',
            enabled: !refreshing,
            onPressed: onRefresh,
          ),
          Expanded(
            child: InkWell(
              key: const ValueKey('detail-tools-purify'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => onPurifyChanged(!purifyEnabled),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.cleaning_services_outlined,
                      size: 18,
                      color: purifyEnabled
                          ? Colors.white
                          : Colors.white54,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        '净化',
                        style: TextStyle(
                          fontSize: 12,
                          color: purifyEnabled
                              ? Colors.white
                              : Colors.white54,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 2),
                    SizedBox(
                      height: 20,
                      child: Switch(
                        value: purifyEnabled,
                        onChanged: onPurifyChanged,
                        materialTapTargetSize:
                            MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    super.key,
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final color = enabled ? Colors.white : Colors.white38;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: enabled ? onPressed : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(fontSize: 12, color: color),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
