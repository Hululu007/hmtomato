import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'xp/xp_window_kit.dart';

/// 一份导入进度：给界面看的三个状态位。
@immutable
class HikerImportProgress {
  const HikerImportProgress({
    this.stage = '准备导入…',
    this.done = 0,
    this.total = 0,
    this.cancelling = false,
  });

  final String stage;
  final int done;
  final int total;
  final bool cancelling;

  /// 有总数时算比例，没总数时给一个「不确定」的短进度。
  double? get fraction => total > 0 ? (done / total).clamp(0.0, 1.0) : null;

  HikerImportProgress copyWith({
    String? stage,
    int? done,
    int? total,
    bool? cancelling,
  }) {
    return HikerImportProgress(
      stage: stage ?? this.stage,
      done: done ?? this.done,
      total: total ?? this.total,
      cancelling: cancelling ?? this.cancelling,
    );
  }
}

/// 海阔备份导入进度窗（壳自带 XP 窗体，不是系统弹窗）。
///
/// 备份包动辄一百多 MB、几千条规则，导一次几十秒到几分钟；没有进度
/// 用户只会看到「点了没反应」然后强杀。这里把「在解哪一步 / 第几条」
/// 明摆出来，右下角取消能立刻停下（已经写进去的条目保留）。
class HikerImportProgressDialog extends StatelessWidget {
  const HikerImportProgressDialog({
    super.key,
    required this.progress,
    this.onCancel,
    this.fileName,
  });

  final ValueListenable<HikerImportProgress> progress;
  final VoidCallback? onCancel;
  final String? fileName;

  @override
  Widget build(BuildContext context) {
    return XpDialogHost(
      child: XpWindowFrame(
        child: XpSurfaceScope(
          darkSurface: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              XpTitleBar(title: '正在导入', onClose: onCancel),
              ValueListenableBuilder<HikerImportProgress>(
                valueListenable: progress,
                builder: (context, value, _) {
                  final fraction = value.fraction;
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (fileName != null && fileName!.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              fileName!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: XpPalette.ink,
                              ),
                            ),
                          ),
                        XpInsetPanel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                value.cancelling ? '正在取消…' : value.stage,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: XpPalette.ink,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                value.total > 0
                                    ? '已处理 ${value.done} / ${value.total} 条'
                                    : '已处理 ${value.done} 条',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: XpPalette.inkSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        XpSegmentedProgress(fraction: fraction ?? 0),
                      ],
                    ),
                  );
                },
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    XpSilverButton(
                      label: '取消',
                      onTap: onCancel ?? () {},
                      enabled: onCancel != null,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
