import 'package:flutter/material.dart';

import '../../actress/import_job_service.dart';
import '../../actress/import_progress_window.dart';
import 'xp_import_progress_dialog.dart';
import 'xp_window_kit.dart';

/// 导入任务最小化后的迷你条（XP 任务栏按钮风格）。
///
/// 2026-12-07 用户令：进度窗能收起来接着导，主界面留一条小条点回去。
/// 小条本身就是「任务还活着」的凭证——任务走到终局时宿主会把它撤掉，
/// 不会留一条点开是「已经结束」的死条。
class ImportProgressMiniBar extends StatelessWidget {
  const ImportProgressMiniBar({
    super.key,
    required this.state,
    required this.onOpen,
  });

  final ImportJobState state;

  /// 点小条：还原进度窗。
  final VoidCallback onOpen;

  /// 「正在导入数据库 66%」——进度未知时不硬编百分比。
  static String labelFor(ImportJobState state) {
    final kind = (state.kindLabel ?? '').trim();
    final verb = kind.isEmpty ? '正在导入数据库' : '正在$kind';
    final fraction = state.progress?.fraction;
    if (fraction == null || fraction <= 0 || fraction >= 1) return verb;
    return '$verb ${(fraction * 100).toStringAsFixed(0)}%';
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${labelFor(state)}，点开看进度',
      child: GestureDetector(
        key: const ValueKey('xp-import-mini-bar'),
        behavior: HitTestBehavior.opaque,
        onTap: onOpen,
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
          decoration: BoxDecoration(
            gradient: XpPalette.titleGradient,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: XpPalette.frameBlue, width: 1.5),
            boxShadow: const [
              BoxShadow(
                color: Color(0x55000000),
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 24,
                height: 20,
                child: CustomPaint(painter: XpDiskIconPainter(active: true)),
              ),
              const SizedBox(width: 7),
              Text(
                labelFor(state),
                key: const ValueKey('xp-import-mini-bar-label'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0x33FFFFFF),
                  borderRadius: BorderRadius.circular(3),
                  border: Border.all(color: const Color(0x88FFFFFF)),
                ),
                child: const Text(
                  '打开',
                  style: TextStyle(color: Colors.white, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 全局迷你条宿主：包在 App 最外层，任务被最小化后右下角浮一条，
/// 点它把导入进度窗弹回来。
///
/// 为什么放全局而不是只放数据库管理页：用户收起窗以后会去别的地方
/// 转（首页、书架），只有全局条才能"随时点回来"；管理页里再放一条
/// 就是两条重复的条。
class ImportProgressMiniBarHost extends StatefulWidget {
  const ImportProgressMiniBarHost({
    super.key,
    required this.child,
    required this.navigatorKey,
    this.service,
    this.controller,
  });

  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;

  /// 测试注入；缺省走进程级单例。
  final ImportJobService? service;
  final ImportProgressWindowController? controller;

  @override
  State<ImportProgressMiniBarHost> createState() =>
      _ImportProgressMiniBarHostState();
}

class _ImportProgressMiniBarHostState extends State<ImportProgressMiniBarHost> {
  ImportJobService get _service => widget.service ?? ImportJobService.instance;
  ImportProgressWindowController get _controller =>
      widget.controller ?? importProgressWindow;

  @override
  void initState() {
    super.initState();
    _service.state.addListener(_onJobState);
  }

  @override
  void dispose() {
    _service.state.removeListener(_onJobState);
    super.dispose();
  }

  /// 任务走到终局：最小化状态归零，迷你条自己消失（不留死条）。
  void _onJobState() {
    if (!_service.state.value.running) _controller.reset();
  }

  /// 点小条：清最小化标记，把进度窗弹回屏幕中央。
  ///
  /// 窗自己负责"任务终局后自动关"，这里只在没开着的时侯弹一次
  /// （连续点两下不会叠两个窗）。
  Future<void> _openWindow() async {
    _controller.restore();
    if (_controller.dialogOpen) return;
    final navContext = widget.navigatorKey.currentContext;
    if (navContext == null) return;
    final state = _service.state.value;
    if (!state.running) return;
    _controller.markDialogOpened();
    await showDialog<void>(
      context: navContext,
      barrierDismissible: false,
      builder: (_) => XpImportProgressDialog(
        job: _service.state,
        onCancel: _service.cancel,
        onMinimize: () => _controller.minimize(_service.state.value),
      ),
    );
    _controller.markDialogClosed();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_controller, _service.state]),
      builder: (context, _) {
        final state = _service.state.value;
        final show = _controller.shouldShowMiniBar(state);
        return Stack(
          children: [
            widget.child,
            if (show)
              Positioned(
                right: 12,
                // 底部导航栏 + 安全区之上，别压在导航条上。
                bottom: MediaQuery.paddingOf(context).bottom + 84,
                child: SafeArea(
                  top: false,
                  left: false,
                  child: ImportProgressMiniBar(
                    state: state,
                    onOpen: _openWindow,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
