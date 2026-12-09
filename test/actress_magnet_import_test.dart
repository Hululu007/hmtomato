import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/actress/actress_magnet_enrich.dart';
import 'package:fqapp/actress/actress_magnet_import.dart';

void main() {
  const magnet1 =
      'magnet:?xt=urn:btih:0123456789ABCDEF0123456789ABCDEF01234567'
      '&dn=SSIS-001%20%E6%B5%8B%E8%AF%95%E7%89%87';
  const magnet2 =
      'magnet:?xt=urn:btih:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
      '&dn=IPX-002';

  test('extractMagnetUrls 混合文本提取去重', () {
    final urls = extractMagnetUrls('看这个 $magnet1\n还有 $magnet2 $magnet1');
    expect(urls, [magnet1, magnet2]);
    expect(magnetHashOf(magnet1), '0123456789abcdef0123456789abcdef01234567');
    expect(magnetDisplayName(magnet1), contains('SSIS-001'));
  });

  test('importText 提番号补全入库，重复不重入', () async {
    SharedPreferences.setMockInitialValues({});
    final store = MagnetImportStore(
      localLookup: (code) async => MagnetEnrichRecord(
        codeKey: code,
        codeDisplay: code,
        cover: 'https://img.example/$code.jpg',
        title: '$code 补全标题',
        actresses: const ['测试女优'],
        source: 'local',
      ),
      onlineLookup: (code) async => null,
    );
    final outcome = await store.importText('$magnet1\n$magnet2');
    expect(outcome.added, 2);
    expect(outcome.enriched, 2);
    expect(store.records.first.code, isNotEmpty);
    expect(
      store.records.map((r) => r.code),
      containsAll(['SSIS-001', 'IPX-002']),
    );
    expect(await store.magnetUrlsForCode('ssis001'), contains(magnet1));

    final again = await store.importText(magnet1);
    expect(again.added, 0);
    expect(again.duplicate, 1);
  });

  test('补不到也入库，导出回灌带增量', () async {
    SharedPreferences.setMockInitialValues({});
    final store = MagnetImportStore(
      localLookup: (code) async => null,
      onlineLookup: (code) async => null,
    );
    final outcome = await store.importText(magnet2);
    expect(outcome.added, 1);
    expect(outcome.enriched, 0);
    expect(store.records.single.code, 'IPX-002');

    final exported = store.exportJson();
    final restored = MagnetImportStore(
      localLookup: (code) async => null,
      onlineLookup: (code) async => null,
    );
    // 同 prefs 已有记录，回灌不重复新增但记录在位。
    expect(await restored.importJson(exported), 0);
    expect(restored.records.single.hash, magnetHashOf(magnet2));
  });
}
