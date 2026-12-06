import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/hiker/haikuo_codec.dart';
import 'package:fqapp/hiker/haikuo_helpers.dart';
import 'package:fqapp/hiker/haikuo_lan_sync.dart';
import 'package:fqapp/hiker/haikuo_lan_sync_panel.dart';
import 'package:fqapp/hiker/haikuo_program.dart';
import 'package:fqapp/hiker/haikuo_store.dart';
import 'package:fqapp/hiker/haikuo_subscription.dart';
import 'package:fqapp/services/external_file_intake.dart';
import 'package:fqapp/services/local_file_import.dart';

typedef _OpenNative = Int32 Function(Pointer<Utf8>, Pointer<Pointer<Void>>);
typedef _OpenDart = int Function(Pointer<Utf8>, Pointer<Pointer<Void>>);
typedef _CloseNative = Int32 Function(Pointer<Void>);
typedef _CloseDart = int Function(Pointer<Void>);
typedef _PrepareNative = Int32 Function(
  Pointer<Void>,
  Pointer<Utf8>,
  Int32,
  Pointer<Pointer<Void>>,
  Pointer<Pointer<Utf8>>,
);
typedef _PrepareDart = int Function(
  Pointer<Void>,
  Pointer<Utf8>,
  int,
  Pointer<Pointer<Void>>,
  Pointer<Pointer<Utf8>>,
);
typedef _StepNative = Int32 Function(Pointer<Void>);
typedef _StepDart = int Function(Pointer<Void>);
typedef _FinalizeNative = Int32 Function(Pointer<Void>);
typedef _FinalizeDart = int Function(Pointer<Void>);
typedef _ColCountNative = Int32 Function(Pointer<Void>);
typedef _ColCountDart = int Function(Pointer<Void>);
typedef _ColNameNative = Pointer<Utf8> Function(Pointer<Void>, Int32);
typedef _ColNameDart = Pointer<Utf8> Function(Pointer<Void>, int);
typedef _ColTypeNative = Int32 Function(Pointer<Void>, Int32);
typedef _ColTypeDart = int Function(Pointer<Void>, int);
typedef _ColIntNative = Int64 Function(Pointer<Void>, Int32);
typedef _ColIntDart = int Function(Pointer<Void>, int);
typedef _ColDoubleNative = Double Function(Pointer<Void>, Int32);
typedef _ColDoubleDart = double Function(Pointer<Void>, int);
typedef _ColTextNative = Pointer<Uint8> Function(Pointer<Void>, Int32);
typedef _ColTextDart = Pointer<Uint8> Function(Pointer<Void>, int);
typedef _ColBytesNative = Int32 Function(Pointer<Void>, Int32);
typedef _ColBytesDart = int Function(Pointer<Void>, int);
typedef _ErrmsgNative = Pointer<Utf8> Function(Pointer<Void>);
typedef _ErrmsgDart = Pointer<Utf8> Function(Pointer<Void>);

class _MiniSqlite {
  _MiniSqlite._() {
    final lib = DynamicLibrary.open('libsqlite3.so.0');
    open = lib.lookupFunction<_OpenNative, _OpenDart>('sqlite3_open');
    close = lib.lookupFunction<_CloseNative, _CloseDart>('sqlite3_close');
    prepare = lib.lookupFunction<_PrepareNative, _PrepareDart>(
      'sqlite3_prepare_v2',
    );
    step = lib.lookupFunction<_StepNative, _StepDart>('sqlite3_step');
    finalize = lib.lookupFunction<_FinalizeNative, _FinalizeDart>(
      'sqlite3_finalize',
    );
    colCount = lib.lookupFunction<_ColCountNative, _ColCountDart>(
      'sqlite3_column_count',
    );
    colName = lib.lookupFunction<_ColNameNative, _ColNameDart>(
      'sqlite3_column_name',
    );
    colType = lib.lookupFunction<_ColTypeNative, _ColTypeDart>(
      'sqlite3_column_type',
    );
    colInt = lib.lookupFunction<_ColIntNative, _ColIntDart>(
      'sqlite3_column_int64',
    );
    colDouble = lib.lookupFunction<_ColDoubleNative, _ColDoubleDart>(
      'sqlite3_column_double',
    );
    colText = lib.lookupFunction<_ColTextNative, _ColTextDart>(
      'sqlite3_column_text',
    );
    colBytes = lib.lookupFunction<_ColBytesNative, _ColBytesDart>(
      'sqlite3_column_bytes',
    );
    errmsg = lib.lookupFunction<_ErrmsgNative, _ErrmsgDart>('sqlite3_errmsg');
  }

  static final instance = _MiniSqlite._();

  late final _OpenDart open;
  late final _CloseDart close;
  late final _PrepareDart prepare;
  late final _StepDart step;
  late final _FinalizeDart finalize;
  late final _ColCountDart colCount;
  late final _ColNameDart colName;
  late final _ColTypeDart colType;
  late final _ColIntDart colInt;
  late final _ColDoubleDart colDouble;
  late final _ColTextDart colText;
  late final _ColBytesDart colBytes;
  late final _ErrmsgDart errmsg;
}

List<Map<String, dynamic>> _queryRows(String path, String sql) {
  final s = _MiniSqlite.instance;
  final pathPtr = path.toNativeUtf8();
  final out = calloc<Pointer<Void>>();
  Pointer<Void> db = nullptr;
  Pointer<Void> stmt = nullptr;
  try {
    final openRc = s.open(pathPtr, out);
    db = out.value;
    if (openRc != 0 || db == nullptr) {
      throw StateError('sqlite3_open 失败 rc=$openRc');
    }
    final sqlPtr = sql.toNativeUtf8();
    final stmtOut = calloc<Pointer<Void>>();
    try {
      final prepareRc = s.prepare(db, sqlPtr, -1, stmtOut, nullptr);
      stmt = stmtOut.value;
      if (prepareRc != 0 || stmt == nullptr) {
        throw StateError('SQL 失败：${s.errmsg(db).toDartString()} ← $sql');
      }
    } finally {
      calloc.free(sqlPtr);
      calloc.free(stmtOut);
    }

    final rows = <Map<String, dynamic>>[];
    while (true) {
      final rc = s.step(stmt);
      if (rc == 100) {
        final row = <String, dynamic>{};
        final count = s.colCount(stmt);
        for (var i = 0; i < count; i++) {
          final name = s.colName(stmt, i).toDartString();
          row[name] = switch (s.colType(stmt, i)) {
            1 => s.colInt(stmt, i),
            2 => s.colDouble(stmt, i),
            3 =>
              s.colText(stmt, i) == nullptr
                  ? ''
                  : s
                        .colText(stmt, i)
                        .cast<Utf8>()
                        .toDartString(length: s.colBytes(stmt, i)),
            4 =>
              s.colText(stmt, i) == nullptr
                  ? <int>[]
                  : s
                        .colText(stmt, i)
                        .asTypedList(s.colBytes(stmt, i))
                        .toList(),
            _ => null,
          };
        }
        rows.add(row);
      } else if (rc == 101) {
        break;
      } else {
        throw StateError('SQL 失败：${s.errmsg(db).toDartString()} ← $sql');
      }
    }
    return rows;
  } finally {
    if (stmt != nullptr) s.finalize(stmt);
    if (db != nullptr) s.close(db);
    calloc.free(pathPtr);
    calloc.free(out);
  }
}

/// HaikuoStore 的测试 dbReader：把字节落临时文件，用系统
/// libsqlite3 真读 articlelistrule。无表时按生产 sqflite 读法
/// 的口径抛「没有找到规则表」，其余 SQLite 错误原样抛给仓库
/// 收成「数据库读取失败」。
Future<List<Map<String, dynamic>>> _readArticleRows(List<int> bytes) async {
  final dir = await Directory.systemTemp.createTemp('hiker_db_reader_');
  final file = File(p.join(dir.path, 'input.db'));
  try {
    await file.writeAsBytes(bytes, flush: true);
    final tables = _queryRows(
      file.path,
      "SELECT name FROM sqlite_master WHERE type='table' AND name='articlelistrule'",
    );
    if (tables.isEmpty) {
      throw const HaikuoFormatException('数据库里没有找到规则表 articlelistrule');
    }
    return _queryRows(file.path, 'SELECT * FROM articlelistrule');
  } finally {
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  }
}

List<int> _fixtureBytes(String name) =>
    File('test/fixtures/$name').readAsBytesSync();

HaikuoProgram _subscriptionProgram({
  required String version,
  required String findRule,
}) {
  final raw = jsonEncode({
    'title': '订阅测试站',
    'url': 'https://sub.example.com/',
    'find_rule': findRule,
    'col_type': 'movie_3',
    'version': int.tryParse(version) ?? version,
    'custom': 'keep-me',
  });
  return HaikuoProgram(
    id: 'sub-program',
    name: '订阅测试站',
    version: version,
    url: 'https://sub.example.com/',
    script: findRule,
    kind: HaikuoKind.rule,
    rawJson: raw,
  );
}

/// 内存假仓库（确认窗组件测试专用）：覆写导入/列表为纯内存
/// 操作，让弹窗链在假时钟区里能同步走完；解析仍走真
/// HaikuoCodec，不是假解析。
class _MemoryHikerStore extends HaikuoStore {
  _MemoryHikerStore(Directory root) : super(rootOverride: root);

  final List<HaikuoProgram> memory = [];

  @override
  Future<List<HaikuoProgram>> list() async => List.of(memory);

  @override
  Future<HaikuoImportResult> importText(
    String text, {
    String origin = '文本',
    Future<HaikuoDuplicateDecision> Function(List<HaikuoDuplicate> duplicates)?
    onDuplicates,
  }) async {
    final programs = HaikuoCodec.parseText(text, origin: origin);
    memory.addAll(programs);
    return HaikuoImportResult(added: programs, updated: const []);
  }

  @override
  Future<HaikuoImportResult> importBytes(
    List<int> bytes, {
    String origin = '文件',
    Future<HaikuoDuplicateDecision> Function(List<HaikuoDuplicate> duplicates)?
    onDuplicates,
  }) async {
    final programs = HaikuoCodec.parseBytes(bytes, origin: origin);
    memory.addAll(programs);
    return HaikuoImportResult(added: programs, updated: const []);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late HaikuoStore store;

  HaikuoStore newStore(Directory dir) =>
      HaikuoStore(rootOverride: dir, dbReader: _readArticleRows);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('hiker_import_plus_');
    store = newStore(root);
    LocalFileImportService.instance.hikerStoreOverride = store;
    ExternalFileIntakeService.instance.hikerStoreOverride = store;
  });

  tearDown(() async {
    LocalFileImportService.instance.hikerStoreOverride = null;
    ExternalFileIntakeService.instance.hikerStoreOverride = null;
    if (await root.exists()) await root.delete(recursive: true);
  });

  group('原版整库直迁：行映射', () {
    test('全字段行逐键对位（四对筛选/三处版式/storage/proxy/ua 等）', () async {
      final rows = await _readArticleRows(
        _fixtureBytes('hiker_backup_full.db'),
      );
      expect(rows.length, 4);
      final rule = haikuoDbRowToRule(rows.first);
      expect(rule, isNotNull);
      final r = rule!;
      expect(r['title'], '夹具全字段站');
      expect(r['url'], 'https://full.example.com/');
      expect(r['find_rule'], 'body&&li;a&&Text');
      expect(r['detail_find_rule'], '*');
      expect(r['sdetail_find_rule'], '*');
      expect(r['searchFind'], 'body&&li;a&&Text');
      expect(r['search_url'], 'https://full.example.com/search?wd=**');
      expect(r['prerule'], 'var x=1;');
      expect(r['storage'], '{"token":"abc"}');
      expect(r['last_chapter_rule'], 'lc');
      expect(r['chapter_find'], 'cf');
      expect(r['movie_find'], 'mf');
      expect(r['col_type'], 'movie_3');
      expect(r['detail_col_type'], 'movie_1');
      expect(r['sdetail_col_type'], 'movie_1');
      expect(r['class_name'], '电影,电视剧');
      expect(r['class_url'], 'movie,tv');
      expect(r['area_name'], '大陆,香港');
      expect(r['area_url'], 'cn,hk');
      expect(r['sort_name'], '最新,最热');
      expect(r['sort_url'], 'new,hot');
      expect(r['year_name'], '2024,2023');
      expect(r['year_url'], '2024,2023');
      expect(r['firstHeader'], '{"Referer":"https://full.example.com/"}');
      expect(r['titlecolor'], '#FF6600');
      expect(r['group'], '夹具分组');
      expect(r['type'], 'video');
      expect(r['ua'], 'FixtureUA/1.0');
      expect(r['proxy'], '127.0.0.1:7890');
      expect(r['author'], '夹具作者');
      expect(r['icon'], 'https://full.example.com/icon.png');
      expect(r['version'], '7');
      expect(r['pages'], '[{"title":"子页甲","url":"hiker://page/a"}]');
      // 记账列不进规则：库内主键与三个时间戳都不带。
      expect(r.containsKey('id'), isFalse);
      expect(r.containsKey('gmtcreate'), isFalse);
      expect(r.containsKey('gmtmodified'), isFalse);
      expect(r.containsKey('lastusetime'), isFalse);
    });

    test("极简行 'None' 空值写法归空、无标题行跳过", () async {
      final rows = await _readArticleRows(
        _fixtureBytes('hiker_backup_full.db'),
      );
      final minimal = haikuoDbRowToRule(rows[1]);
      expect(minimal, isNotNull);
      expect(minimal!['title'], '夹具极简站');
      expect(minimal['url'], '');
      // pages 是字符串时原样带（'None' 也原样，运行时再解）。
      expect(minimal['pages'], 'None');
      expect(minimal['searchFind'], '');
      expect(haikuoDbRowToRule(rows[2]), isNull);
    });
  });

  group('原版整库直迁：仓库导入与坏库口径', () {
    test('整库导入：同名只留一份（后行胜出）、极简行入', () async {
      final result = await store.importBytes(
        _fixtureBytes('hiker_backup_full.db'),
        origin: '测试整库',
      );
      // 结果口径是新增+替换计数（2 新增＋1 替换＝3），仓库里
      // 实际只留 2 条（同名只留一份，见下面 list 断言）。
      expect(result.total, 3);
      expect(result.replacedNames, contains('夹具全字段站'));
      final programs = await store.list();
      expect(programs.length, 2);
      final full = programs.singleWhere((e) => e.name == '夹具全字段站');
      expect(full.url, 'https://full2.example.com/');
      expect(full.version, '8');
      expect(programs.map((e) => e.name), contains('夹具极简站'));
    });

    test('半库（样例 10 列 schema）照样整库导入', () async {
      final result = await store.importBytes(
        _fixtureBytes('hiker_backup_half.db'),
        origin: '测试半库',
      );
      expect(result.total, 1);
      final programs = await store.list();
      expect(programs.single.name, '半库样例站');
      expect(programs.single.version, '3');
      expect(programs.single.group, '样例分组');
    });

    test('无规则表：探针 false、导入报「没有找到规则表」', () async {
      final bytes = _fixtureBytes('hiker_backup_notable.db');
      expect(await store.isHikerRuleDatabase(bytes), isFalse);
      await expectLater(
        store.importBytes(bytes, origin: '测试无表库'),
        throwsA(
          isA<HaikuoFormatException>().having(
            (e) => e.message,
            'message',
            contains('没有找到规则表'),
          ),
        ),
      );
    });

    test('损坏库：导入报「数据库读取失败」中文实因', () async {
      final bytes = _fixtureBytes('hiker_backup_corrupt.db');
      await expectLater(
        store.importBytes(bytes, origin: '测试坏库'),
        throwsA(
          isA<HaikuoFormatException>().having(
            (e) => e.message,
            'message',
            contains('数据库读取失败'),
          ),
        ),
      );
    });
  });

  group('导入分发：.db 两路都进海阔仓库', () {
    test('本地多选分发：整库成站、汇总带影视区与 hiker 站 id', () async {
      final batch = await LocalFileImportService.instance.importPickedFiles([
        (
          name: 'hiker_backup_full.db',
          bytes: _fixtureBytes('hiker_backup_full.db'),
          error: null,
        ),
      ]);
      expect(batch.successCount, 1);
      expect(batch.failureCount, 0);
      expect(batch.summaryText, contains('夹具全字段站（影视区）'));
      expect(batch.summaryText, contains('夹具极简站（影视区）'));
      // 新增 2＋替换 1：id 列表 3 条（替换条与被替条同 id）。
      expect(batch.importedSiteIds.length, 3);
      expect(
        batch.importedSiteIds.every((id) => id.startsWith('hiker:')),
        isTrue,
      );
      expect((await store.list()).length, 2);
    });

    test('文本冒充 .db：报「不是有效的数据库文件」', () async {
      final batch = await LocalFileImportService.instance.importPickedFiles([
        (
          name: 'fake.db',
          bytes: utf8.encode('this is not sqlite'),
          error: null,
        ),
      ]);
      expect(batch.successCount, 0);
      expect(batch.failureCount, 1);
      expect(batch.results.single.error, contains('不是有效的数据库文件'));
      expect(await store.list(), isEmpty);
    });

    test('外部打开分发：.db 直迁、结果带站 id', () async {
      final result = await ExternalFileIntakeService.instance.importFile(
        name: 'hiker_backup_full.db',
        path: 'test/fixtures/hiker_backup_full.db',
      );
      expect(result.ok, isTrue);
      expect(result.message, contains('已从海阔数据库导入 3 个规则'));
      expect(result.siteIds.length, 3);
      expect((await store.list()).length, 2);
    });
  });

  group('局域网同步：接收端起停与推送', () {
    test('起停、令牌门、文件/文本推送回调', () async {
      // 测试绑定默认把 HttpClient 换成回 400 的假件：摘掉才
      // 能真连本机回环（cached_dramas_page_test 同款口径）。
      final savedOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = savedOverrides);
      final server = HaikuoLanSyncServer(tokenOverride: 'test-token');
      final pushes = <HaikuoLanPush>[];
      server.onPush = pushes.add;
      await server.start(bindAddress: InternetAddress.loopbackIPv4);
      addTearDown(server.stop);
      expect(server.running, isTrue);
      final port = server.port;
      expect(port, isNotNull);
      final base = 'http://127.0.0.1:$port';
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      Future<(int, String)> send(
        String method,
        String path, {
        List<int>? body,
        Map<String, String>? headers,
      }) async {
        final request = await client.openUrl(method, Uri.parse('$base$path'));
        headers?.forEach(request.headers.set);
        if (body != null) {
          request.contentLength = body.length;
          request.add(body);
        }
        final response = await request.close();
        return (response.statusCode, await utf8.decodeStream(response));
      }

      final (pageStatus, pageBody) = await send('GET', server.basePath);
      expect(pageStatus, 200);
      expect(pageBody, contains('海阔规则局域网同步'));

      final (noTokenStatus, _) = await send('GET', '/');
      expect(noTokenStatus, 404);

      final payload = utf8.encode('{"title":"局域网文件站"}');
      final (pushStatus, pushBody) = await send(
        'POST',
        '${server.basePath}/push',
        body: payload,
        headers: {'X-File-Name': 'rule.json'},
      );
      expect(pushStatus, 200);
      expect(pushBody, contains('已送达'));
      expect(pushes.length, 1);
      expect(pushes.single.isText, isFalse);
      expect(pushes.single.fileName, 'rule.json');
      expect(pushes.single.bytes, payload);
      expect(pushes.single.remoteAddress, '127.0.0.1');

      final (textStatus, _) = await send(
        'POST',
        '${server.basePath}/push-text',
        body: utf8.encode('￥口令样例'),
      );
      expect(textStatus, 200);
      expect(pushes.length, 2);
      expect(pushes.last.isText, isTrue);
      expect(pushes.last.text, '￥口令样例');

      await server.stop();
      expect(server.running, isFalse);
      // 停后拒连要用新客户端探：旧客户端的 keep-alive 连接被
      // 服务端强关时报的是 HttpException，不是连接拒绝。
      final probe = HttpClient();
      addTearDown(() => probe.close(force: true));
      await expectLater(
        probe.getUrl(Uri.parse('$base${server.basePath}')),
        throwsA(isA<SocketException>()),
      );
    });
  });

  group('局域网同步：确认窗把关', () {
    // 组件测试里真文件 IO 在假时钟区完不成（site_import_flow
    // _test 同款结论），而确认门要验的是「弹窗决定进不进仓」
    // 本身：这里注入内存假仓库（只覆写 importText/list），
    // 真仓库的落盘导入由上面各组真 IO 测试钉住。
    testWidgets('取消不入库、确认才入库', (tester) async {
      final memoryStore = _MemoryHikerStore(root);
      final push = HaikuoLanPush.text(
        text: jsonEncode({
          'title': '局域网测试站',
          'url': 'https://lan.example.com/',
          'find_rule': 'body&&li;a&&Text',
          'col_type': 'movie_3',
        }),
        remoteAddress: '192.168.1.8',
      );
      Future<({bool imported, String message, List<String> siteIds})>? outcome;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    outcome = HaikuoLanSyncPanel.confirmAndImport(
                      context,
                      store: memoryStore,
                      push: push,
                    );
                  },
                  child: const Text('模拟推送'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('模拟推送'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('hiker-lan-confirm-dialog')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('hiker-lan-confirm-cancel')));
      await tester.pumpAndSettle();
      final cancelled = await outcome!;
      expect(cancelled.imported, isFalse);
      expect(cancelled.message, contains('已取消'));
      expect(await memoryStore.list(), isEmpty);

      outcome = null;
      await tester.tap(find.text('模拟推送'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hiker-lan-confirm-ok')));
      await tester.pumpAndSettle();
      final confirmed = await outcome!;
      expect(confirmed.imported, isTrue);
      expect(confirmed.siteIds.length, 1);
      expect((await memoryStore.list()).map((e) => e.name), ['局域网测试站']);
    });
  });

  group('订阅式分享', () {
    test('版本比较：数字段逐段比、v 前缀与纯数字同值、空最小', () {
      expect(compareHaikuoVersions('2', '1'), greaterThan(0));
      expect(compareHaikuoVersions('1', '2'), lessThan(0));
      expect(compareHaikuoVersions('v16', '16'), 0);
      expect(compareHaikuoVersions('2026.12.30', '2026.12.9'), greaterThan(0));
      expect(compareHaikuoVersions('1.0', '1'), 0);
      expect(compareHaikuoVersions('', '1'), lessThan(0));
    });

    test('导出订阅单元：整条规则带 version（数字写数字、原字段保留）', () {
      final unit = buildSubscriptionUnitJson(
        _subscriptionProgram(version: '2', findRule: 'body&&li;a&&Text'),
      );
      final decoded = jsonDecode(unit) as Map<String, dynamic>;
      expect(decoded['title'], '订阅测试站');
      expect(decoded['version'], 2);
      expect(decoded['custom'], 'keep-me');
      expect(decoded['find_rule'], 'body&&li;a&&Text');
    });

    test('登记持久化：写盘后新实例读得回', () async {
      final subs = HaikuoSubscriptionStore(haikuoStore: store);
      await subs.register(
        program: _subscriptionProgram(
          version: '1',
          findRule: 'body&&li;a&&Text',
        ),
        sourceUrl: 'https://sub.example.com/rule.json',
      );
      final listed = await subs.list();
      expect(listed.length, 1);
      expect(listed.single.name, '订阅测试站');
      expect(listed.single.version, '1');
      expect(listed.single.sourceUrl, 'https://sub.example.com/rule.json');
      expect(
        await File(p.join(root.path, 'subscriptions.json')).exists(),
        isTrue,
      );
      final reread = await HaikuoSubscriptionStore(haikuoStore: store).list();
      expect(reread.single.programId, 'sub-program');
    });

    test('检查更新：有新版/同版无更新/垃圾回包中文错', () async {
      final sub = HaikuoSubscription(
        programId: 'sub-program',
        name: '订阅测试站',
        sourceUrl: 'https://sub.example.com/rule.json',
        version: '1',
      );

      final v2 = HaikuoSubscriptionStore(
        haikuoStore: store,
        httpClient: http_testing.MockClient((request) async {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'title': '订阅测试站',
                'url': 'https://sub.example.com/',
                'find_rule': 'body&&div.new;a&&Text',
                'col_type': 'movie_3',
                'version': 2,
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      final checkV2 = await v2.check(sub);
      expect(checkV2.error, isEmpty);
      expect(checkV2.hasUpdate, isTrue);
      expect(checkV2.remoteVersion, '2');

      final v1 = HaikuoSubscriptionStore(
        haikuoStore: store,
        httpClient: http_testing.MockClient((request) async {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'title': '订阅测试站',
                'url': 'https://sub.example.com/',
                'find_rule': 'body&&li;a&&Text',
                'col_type': 'movie_3',
                'version': 1,
              }),
            ),
            200,
          );
        }),
      );
      final checkV1 = await v1.check(sub);
      expect(checkV1.error, isEmpty);
      expect(checkV1.hasUpdate, isFalse);

      final garbage = HaikuoSubscriptionStore(
        haikuoStore: store,
        httpClient: http_testing.MockClient((request) async {
          return http.Response('this is not a rule', 200);
        }),
      );
      final checkGarbage = await garbage.check(sub);
      expect(checkGarbage.hasUpdate, isFalse);
      expect(checkGarbage.error, isNotEmpty);
    });

    test('应用更新：原位替换不堆份、登记版本推进', () async {
      final local = _subscriptionProgram(
        version: '1',
        findRule: 'body&&li;a&&Text',
      );
      await store.addAll([local], origin: '测试订阅');
      final subs = HaikuoSubscriptionStore(
        haikuoStore: store,
        httpClient: http_testing.MockClient((request) async {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'title': '订阅测试站',
                'url': 'https://sub.example.com/',
                'find_rule': 'body&&div.new;a&&Text',
                'col_type': 'movie_3',
                'version': 2,
              }),
            ),
            200,
          );
        }),
      );
      await subs.register(
        program: local,
        sourceUrl: 'https://sub.example.com/rule.json',
      );
      final check = await subs.check((await subs.list()).single);
      expect(check.hasUpdate, isTrue);
      final result = await subs.applyUpdate(check);
      expect(result.total, 1);
      final programs = await store.list();
      expect(programs.length, 1);
      expect(programs.single.id, 'sub-program');
      expect(programs.single.version, '2');
      expect(programs.single.script, 'body&&div.new;a&&Text');
      final listed = await subs.list();
      expect(listed.single.version, '2');
      expect(listed.single.programId, 'sub-program');
    });
  });
}
