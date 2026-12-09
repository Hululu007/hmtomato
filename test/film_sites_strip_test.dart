import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/builtin_core_mode.dart';
import 'package:fqapp/services/source_registry.dart';
import 'package:fqapp/services/site_library.dart';

/// 2026-12-08 用户令：「这版影视区不带站点，把站点剥离出来上传插件市场」。
///
/// 剥离口径落在两处，这里各钉一条：
/// 1. 站点库里 `type=video` 的影视站，没装「影视站点合集」前不登记；
/// 2. 同一批站里短剧（drama）/ 小说 / 漫画 / 听书照常登记，别把整库搞没。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  SiteLibraryStation station(String id, String type, String name) =>
      SiteLibraryStation(
        siteId: 'seed_$id',
        canonId: id,
        name: name,
        kind: 'pyImport',
        zone: type,
        contentType: type,
        isAdult: true,
        sortOrder: 0,
        fileName: '$id.py',
        codeFilePath: '/tmp/none/$id.py',
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    BuiltinCoreMode.debugSetInstalled(false);
    SourceRegistry.instance.debugResetForTest();
    SourceRegistry.instance.debugSqlImportedOverride = true;
    SourceRegistry.instance.debugSqlStationsOverride = [
      station('film1', 'video', '🔞影视站一'),
      station('film2', 'video', '🔞影视站二'),
      station('short1', 'drama', '🔞某短剧站'),
      station('novel1', 'novel', '某小说站'),
      station('comic1', 'comic', '某漫画站'),
      station('audio1', 'audio', '某听书站'),
    ];
  });

  tearDown(() {
    SourceRegistry.instance.debugResetForTest();
  });

  test('空壳没解锁：影视/短剧站不登记，小说/漫画/听书照常登记', () async {
    await SourceRegistry.instance.syncSqlSites();
    final ids = {for (final e in SourceRegistry.instance.custom) e.id};
    expect(ids.contains('seed_film1'), isFalse);
    expect(ids.contains('seed_film2'), isFalse);
    expect(ids.contains('seed_short1'), isFalse);
    expect(ids.contains('seed_novel1'), isTrue);
    expect(ids.contains('seed_comic1'), isTrue);
    expect(ids.contains('seed_audio1'), isTrue);
  });

  test('解锁后（装完影视站点合集）：影视站全部回来', () async {
    await SourceRegistry.instance.setFilmSitesUnlocked(true);
    final ids = {for (final e in SourceRegistry.instance.custom) e.id};
    expect(ids.contains('seed_film1'), isTrue);
    expect(ids.contains('seed_film2'), isTrue);
    expect(ids.contains('seed_short1'), isTrue);
    expect(SourceRegistry.instance.filmSitesUnlocked, isTrue);
  });
}
