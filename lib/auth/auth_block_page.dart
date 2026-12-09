import 'package:flutter/material.dart';

/// 鉴权拦住时的整页提示（不闪退，见 AuthVerdict.blocked）。
///
/// 只给用户看结论，不显示原因码、频道地址、签名这些内部信息。
/// [onRetry] 非空时给「重试」按钮：网络恢复后不用杀进程重开，
/// 点一下重新跑鉴权门（判定规则不变，只是再拉一次）。
class AuthBlockApp extends StatefulWidget {
  const AuthBlockApp({super.key, required this.message, this.onRetry});

  final String message;

  /// 返回新的提示文案；返回 null 表示已放行（调用方已切走界面）。
  final Future<String?> Function()? onRetry;

  @override
  State<AuthBlockApp> createState() => _AuthBlockAppState();
}

class _AuthBlockAppState extends State<AuthBlockApp> {
  late String _message = widget.message;
  bool _retrying = false;

  Future<void> _retry() async {
    final onRetry = widget.onRetry;
    if (onRetry == null || _retrying) return;
    setState(() => _retrying = true);
    try {
      final next = await onRetry();
      if (!mounted || next == null) return;
      setState(() => _message = next);
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final paused = _message.contains('暂停');
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: const Color(0xFF0E1116),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  paused ? Icons.pause_circle_outline : Icons.shield_outlined,
                  size: 64,
                  color: Colors.white70,
                ),
                const SizedBox(height: 20),
                Text(
                  _message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  paused
                      ? '服务恢复后重新打开即可。'
                      : '网络恢复后点重试，或重新打开应用再试一次。',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white54, fontSize: 13),
                ),
                if (widget.onRetry != null) ...[
                  const SizedBox(height: 24),
                  OutlinedButton(
                    onPressed: _retrying ? null : _retry,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white38),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 36,
                        vertical: 12,
                      ),
                    ),
                    child: Text(_retrying ? '重试中…' : '重试'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
