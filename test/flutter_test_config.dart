import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/builtin_site_modules.dart';
import 'package:fqapp/services/midnight_gate.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  // 12.72 gate 修红：没自带 mock 的文件一碰 SharedPreferences 就
  // MissingPluginException(getAll)（CI 37 条），path_provider 同理。
  // 全局装空 mock + 临时目录通道，文件内 setMockInitialValues 仍可覆盖。
  SharedPreferences.setMockInitialValues(<String, Object>{});
  // 18 成人开关默认关（真机口径）；既有成人分档/站表用例按开启态测，
  // 开关本身的默认关/过滤由 adult_toggle_test 显式覆盖。
  MidnightGate.activated.value = true;
  final tmp = Directory.systemTemp.path;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async {
    switch (call.method) {
      case 'getApplicationDocumentsDirectory':
      case 'getApplicationSupportDirectory':
      case 'getApplicationCacheDirectory':
      case 'getTemporaryDirectory':
      case 'getExternalStorageDirectory':
        return tmp;
      case 'getExternalCacheDirectories':
      case 'getExternalStorageDirectories':
        return <String>[tmp];
      default:
        return null;
    }
  });
  try {
    await BuiltinSiteModules.load();
  } catch (_) {
    // 清单读不到时走 drama_sites.dart 的兜底表，测试自己会说话。
  }
  await testMain();
}
