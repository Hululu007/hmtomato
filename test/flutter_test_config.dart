import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/builtin_site_modules.dart';

/// 全局测试引导（Flutter 约定的 `test/flutter_test_config.dart`）。
///
/// 2026-12-07：内置站点表改成模块清单驱动（`assets/builtin_sites/modules.json`
/// 是唯一真源），站点表不再是编译期常量。真机上由 `main()` 装载；测试里
/// 没跑 `main()`，所以在这里统一装一次，否则 `dramaSites` 只剩兜底那一站，
/// 所有依赖站点表的断言都会假失败。
///
/// 装载失败不拦测试：各用例该暴露的问题照样暴露（只是会看到兜底表）。
Future<void> testExecutable(Future<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  try {
    await BuiltinSiteModules.load();
  } catch (_) {
    // 清单读不到时走 drama_sites.dart 的兜底表，测试自己会说话。
  }
  await testMain();
}
