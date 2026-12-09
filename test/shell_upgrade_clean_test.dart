import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/shell_upgrade_clean.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('decide', () {
    test('done skips', () {
      expect(
        ShellUpgradeClean.decide(done: true, hasPriorData: true),
        ShellCleanAction.skip,
      );
    });
    test('fresh install marks only', () {
      expect(
        ShellUpgradeClean.decide(done: false, hasPriorData: false),
        ShellCleanAction.markOnly,
      );
    });
    test('upgrade with prior data cleans', () {
      expect(
        ShellUpgradeClean.decide(done: false, hasPriorData: true),
        ShellCleanAction.clean,
      );
    });
  });

  group('shouldRemoveSource', () {
    test('keeps fanqie/hongguo and reading', () {
      expect(ShellUpgradeClean.shouldRemoveSource(id: 'original', contentType: 'video'), isFalse);
      expect(ShellUpgradeClean.shouldRemoveSource(id: 'hongguo', contentType: 'video'), isFalse);
      expect(ShellUpgradeClean.shouldRemoveSource(id: 'hgtvmirror', contentType: 'video'), isFalse);
      expect(ShellUpgradeClean.shouldRemoveSource(id: 'x', contentType: 'novel'), isFalse);
      expect(ShellUpgradeClean.shouldRemoveSource(id: 'x', contentType: 'audio'), isFalse);
    });
    test('removes other video sites', () {
      expect(ShellUpgradeClean.shouldRemoveSource(id: 'jable', contentType: 'video'), isTrue);
      expect(ShellUpgradeClean.shouldRemoveSource(id: 'x', contentType: ''), isTrue);
    });
  });

  test('runOnce cleans once then skips', () async {
    SharedPreferences.setMockInitialValues({'juhe_custom_sources': '[]'});
    var cleans = 0;
    final first = await ShellUpgradeClean.runOnce(
      cleanOverride: () async => cleans++,
      hasPriorDataOverride: true,
    );
    expect(first, ShellCleanAction.clean);
    expect(cleans, 1);
    final second = await ShellUpgradeClean.runOnce(
      cleanOverride: () async => cleans++,
      hasPriorDataOverride: true,
    );
    expect(second, ShellCleanAction.skip);
    expect(cleans, 1);
  });

  test('fresh install does not clean', () async {
    SharedPreferences.setMockInitialValues({});
    var cleans = 0;
    final action = await ShellUpgradeClean.runOnce(
      cleanOverride: () async => cleans++,
      hasPriorDataOverride: false,
    );
    expect(action, ShellCleanAction.markOnly);
    expect(cleans, 0);
  });
}
