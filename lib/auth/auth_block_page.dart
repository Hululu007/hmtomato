import 'package:flutter/material.dart';

/// 鉴权拦住时的整页提示（不闪退，见 AuthVerdict.blocked）。
///
/// 只给用户看结论，不显示原因码、频道地址、签名这些内部信息。
class AuthBlockApp extends StatelessWidget {
  const AuthBlockApp({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final paused = message.contains('暂停');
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
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  paused ? '服务恢复后重新打开即可。' : '稍后重新打开应用再试一次。',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white54, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
