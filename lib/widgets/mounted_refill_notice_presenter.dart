// 挂载库后台补线「补好提醒」呈现器（2026-12-05 用户三令）：
//
// - 只报喜不报忧：补线成功才出现，失败静默（服务层根本
//   不发失败事件）。
// - 形态是顶部浮层卡、不是模态弹窗：不挡操作，**2 秒自
//   动消失**（用户定版时长），消失前点它直达该作品详情
//   页去播。
// - 合并：短时间内多部补成只出一张卡（「已补好 N 部」＋
//   第一部名），不连环轰炸；点卡去第一部。
// - 只提醒一次：卡展示后逐部把覆盖层 refillNoticeDone
//   标记落盘，服务层下次补成同作品也不再发事件。
// - 用户已退出 App 就不弹：事件只活在本进程内（服务是内
//   存单例），进程没了事件自然没了；App 在后台时先攒着，
//   回到前台再出（不出也不留到下次冷启）。
//
// 绑定在主程序根组件首帧后做一次（main.dart，与
// ExternalIntakePresenter 同点位），绑定幂等。

import 'dart:async';

import 'package:flutter/material.dart';

import '../actress/actress_adapter_repository.dart';
import '../actress/actress_adapter_store.dart';
import '../actress/mounted_library.dart';
import '../actress/mounted_library_detail_page.dart';
import '../actress/mounted_line_refill.dart';

/// 补好提醒卡点开后要打开的详情页（测试注入占位页；生产
/// 缺省按结果装配真的挂载详情页）。
typedef MountedRefillDetailBuilder =
    Widget Function(MountedRefillOutcome outcome);

class MountedRefillNoticePresenter with WidgetsBindingObserver {
  MountedRefillNoticePresenter._();

  static final MountedRefillNoticePresenter instance =
      MountedRefillNoticePresenter._();

  /// 测试用新实例（生产只用 [instance] 单例、只绑一次）。
  factory MountedRefillNoticePresenter.testInstance() =>
      MountedRefillNoticePresenter._();

  GlobalKey<NavigatorState>? _navigatorKey;
  MountedLineRefillService? _service;
  MountedRefillDetailBuilder? _detailBuilder;
  StreamSubscription<MountedRefillOutcome>? _subscription;

  /// 合并窗：这段时间里到达的补成事件并成一张卡。
  Duration batchWindow = const Duration(milliseconds: 800);

  /// 卡的停留时长（用户定版 2 秒，到期自动消失）。
  Duration visibleDuration = const Duration(seconds: 2);

  final List<MountedRefillOutcome> _pending = <MountedRefillOutcome>[];
  Timer? _batchTimer;
  Timer? _dismissTimer;
  OverlayEntry? _entry;
  bool _observing = false;

  void bind(
    GlobalKey<NavigatorState> navigatorKey, {
    MountedLineRefillService? service,
    MountedRefillDetailBuilder? detailBuilder,
  }) {
    if (_navigatorKey != null || _subscription != null) return;
    _navigatorKey = navigatorKey;
    _service = service ?? MountedLineRefillService.instance;
    _detailBuilder = detailBuilder;
    _subscription = _service!.completions.listen(_onOutcome);
    if (!_observing) {
      _observing = true;
      WidgetsBinding.instance.addObserver(this);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _flush();
  }

  void _onOutcome(MountedRefillOutcome outcome) {
    _pending.add(outcome);
    _batchTimer ??= Timer(batchWindow, _flush);
  }

  void _flush() {
    if (_pending.isEmpty || _entry != null) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      // 在后台：攒着，回到前台再出（进程被杀就自然消亡，
      // 不留下次冷启弹）。
      return;
    }
    final navigator = _navigatorKey?.currentState;
    final overlay = navigator?.overlay;
    if (navigator == null || overlay == null) return;
    final batch = [..._pending];
    _pending.clear();
    final first = batch.first;
    final entry = OverlayEntry(
      builder: (context) => _NoticeCard(
        batch: batch,
        onTap: () => _openDetail(first),
        onClose: _dismiss,
      ),
    );
    _entry = entry;
    overlay.insert(entry);
    _dismissTimer = Timer(visibleDuration, _dismiss);
    // 展示即落「已提醒」标记：这批作品以后补成不再弹。
    final service = _service;
    if (service != null) {
      for (final outcome in batch) {
        unawaited(
          service.markNoticeDone(outcome.mountPath, outcome.item.rowKey),
        );
      }
    }
  }

  void _dismiss() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    _entry?.remove();
    _entry = null;
    // 卡消失后若合并窗里又攒了新的，接着出下一张。
    if (_pending.isNotEmpty) {
      _batchTimer ??= Timer(batchWindow, _flush);
    }
  }

  Future<void> _openDetail(MountedRefillOutcome outcome) async {
    _dismiss();
    final navigator = _navigatorKey?.currentState;
    if (navigator == null) return;
    final builder = _detailBuilder;
    if (builder != null) {
      await navigator.push(
        MaterialPageRoute<void>(builder: (_) => builder(outcome)),
      );
      return;
    }
    MountedRowOverlay? overlay;
    try {
      overlay = await MountedOverlayStore.instance.read(
        outcome.mountPath,
        outcome.item.rowKey,
      );
    } catch (_) {
      overlay = null;
    }
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => MountedLibraryDetailPage(
          mountPath: outcome.mountPath,
          mountName: outcome.mountName,
          item: outcome.item.withOverlay(overlay),
          repository: XiuxianAppRepository.shared,
          store: LocalStore(),
        ),
      ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    required this.batch,
    required this.onTap,
    required this.onClose,
  });

  final List<MountedRefillOutcome> batch;
  final VoidCallback onTap;
  final VoidCallback onClose;

  String get _text {
    final first = batch.first;
    final title = first.item.title.trim();
    final name = title.isNotEmpty ? '《$title》' : '《${first.code}》';
    if (batch.length == 1) {
      final code = first.code.trim();
      return code.isNotEmpty && title.isNotEmpty
          ? '$name（$code）的线路补好了，点这里直接播'
          : '$name 的线路补好了，点这里直接播';
    }
    return '已补好 ${batch.length} 部作品的线路（含$name），点这里播第一部';
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.of(context).padding;
    return Positioned(
      top: padding.top + 10,
      left: 16,
      right: 16,
      child: Material(
        key: const ValueKey('mounted-refill-notice'),
        elevation: 6,
        borderRadius: BorderRadius.circular(12),
        color: Theme.of(context).colorScheme.primaryContainer,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
            child: Row(
              children: [
                Icon(
                  Icons.check_circle_outline,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _text,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.35,
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: onClose,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
