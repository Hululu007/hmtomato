import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/hiker/haikuo_backup_import.dart';
import 'package:fqapp/hiker/haikuo_program.dart';
import 'package:fqapp/hiker/haikuo_store.dart';

/// 备导入这条链的三处关键点（2026-12-06 闪退那单）：
/// 1. 大正文条目落盘压起来、读回来一字不差（否则列表把整库明文
///    解进内存，装了就闪退）；
/// 2. 备份包的 zip 能只解一个条目、内容与未压缩原件一致；
/// 3. 直接按条目 Map 并库（大备份走的路）不丢条、同名替换不堆叠。
void main() {
  test('正文压缩：大 script 落盘再读回来完全一致', () {
    final body = List.generate(
      400,
      (i) => 'var a$i = "第 $i 行规则 {$i}";',
    ).join('\n');
    final program = HaikuoProgram(
      id: 'x1',
      name: '大规则',
      script: body,
      rawJson: '{"title":"大规则","find_rule":"$body"}',
      kind: HaikuoKind.script,
    );
    final json = program.toJson();
    expect(json['body'], isNotNull, reason: '大正文应该压成 body');
    expect(json['script'], isNull, reason: '压缩后不再落明文');

    final back = HaikuoProgram.fromJson(json);
    expect(back.script, equals(body));
    expect(back.rawJson.contains('find_rule'), isTrue);
  });

  test('小正文仍走明文（排错方便）', () {
    final program = HaikuoProgram(id: 'x2', name: '小规则', script: 'js:1');
    final json = program.toJson();
    expect(json['script'], equals('js:1'));
    expect(json['body'], isNull);
  });

  test('备份 zip 只解一个条目，解出内容与原件一致', () async {
    const zipPath =
        '/var/deepbot/uploads/8766992921/1796556312_hikerV8.83.zip';
    final zip = File(zipPath);
    if (!zip.existsSync()) {
      // 附件过了保留期就跳过，不把 CI 弄红
      return;
    }
    final entries = await HikerZipIndex.read(zip);
    expect(entries.length, greaterThanOrEqualTo(3));
    final db = entries.firstWhere(
      (e) => e.name.toLowerCase().endsWith('hiker_54.db'),
    );
    expect(db.method, 8);
    final tmp = File(
      '${Directory.systemTemp.path}/hiker_zip_probe_'
      '${DateTime.now().microsecondsSinceEpoch}.db',
    );
    await HikerZipIndex.extractTo(zip, db, tmp.path);
    final size = await tmp.length();
    expect(size, equals(db.uncompressedSize));
    final head = await tmp.openRead(0, 16).expand((e) => e).toList();
    expect(String.fromCharCodes(head.take(15)), 'SQLite format 3');
    await tmp.delete();
  });

  test('按条目 Map 直接并库：不丢条、同名替换不堆叠', () async {
    final dir = Directory.systemTemp.createTempSync('hiker_store_test');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final store = HaikuoStore(rootOverride: dir);
    await store.mergeJsonEntries([
      {
        'id': 'a',
        'name': '站A',
        'script': 'js:a',
        'importedAt': '2026-01-01T00:00:00Z',
      },
      {
        'id': 'b',
        'name': '站B',
        'script': 'js:b',
        'importedAt': '2026-01-02T00:00:00Z',
      },
    ]);
    expect((await store.list()).length, 2);

    final written = await store.mergeJsonEntries([
      {
        'id': 'b2',
        'name': '站B',
        'script': 'js:b-new',
        'importedAt': '2026-02-01T00:00:00Z',
      },
    ]);
    expect(written, 1);
    final programs = await store.list();
    expect(programs.length, 2);
    final replaced = programs.firstWhere((p) => p.name == '站B');
    expect(replaced.id, 'b', reason: '同名替换要沿用旧 id');
    expect(replaced.script, 'js:b-new');
  });
}
