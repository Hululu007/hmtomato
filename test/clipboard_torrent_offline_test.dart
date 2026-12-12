// 12.92 补改：离线页剪贴板磁力自动填充（判定/已处理签名/
// 提交后清框）+ 种子文件解析（bencode/infohash）+ 种子目录
// 自动扫描进页自动提交。
import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/cloud_drive/clipboard_magnet.dart';
import 'package:fqapp/cloud_drive/cloud_115_offline.dart';
import 'package:fqapp/cloud_drive/cloud_pan115_offline_page.dart';
import 'package:fqapp/cloud_drive/torrent_file.dart';
import 'package:fqapp/cloud_drive/torrent_scan.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _h1 = '0123456789ABCDEF0123456789ABCDEF01234567';
const _h2 = 'FEDCBA9876543210FEDCBA9876543210FEDCBA98';

List<int> _bstr(String s) {
  final bytes = utf8.encode(s);
  return [...ascii.encode('${bytes.length}:'), ...bytes];
}

List<int> _bbytes(List<int> bytes) => [
  ...ascii.encode('${bytes.length}:'),
  ...bytes,
];

/// 构造一颗真实结构的 v1 种子，回 (整文件字节, info 段字节)。
(List<int>, List<int>) _makeTorrent({String name = '测试影片 ABC-123'}) {
  final info = <int>[
    ...ascii.encode('d'),
    ..._bstr('length'),
    ...ascii.encode('i123456789e'),
    ..._bstr('name'),
    ..._bstr(name),
    ..._bstr('piece length'),
    ...ascii.encode('i262144e'),
    ..._bstr('pieces'),
    ..._bbytes(List<int>.filled(20, 0xAB)),
    ...ascii.encode('e'),
  ];
  final file = <int>[
    ...ascii.encode('d'),
    ..._bstr('announce'),
    ..._bstr('udp://tracker.example.com:6969/announce'),
    ..._bstr('info'),
    ...info,
    ...ascii.encode('e'),
  ];
  return (file, info);
}

void main() {
  group('剪贴板磁力填充判定', () {
    test('无磁力/空剪贴板不填', () {
      expect(
        clipboardMagnetFill(
          clipboardText: '随便一段文字',
          currentInput: '',
          handledSignature: null,
        ),
        isNull,
      );
      expect(
        clipboardMagnetFill(
          clipboardText: null,
          currentInput: '',
          handledSignature: null,
        ),
        isNull,
      );
    });

    test('输入框已有内容不覆盖', () {
      expect(
        clipboardMagnetFill(
          clipboardText: 'magnet:?xt=urn:btih:$_h1',
          currentInput: 'magnet:?xt=urn:btih:$_h2',
          handledSignature: null,
        ),
        isNull,
      );
    });

    test('多条磁力去重填充，签名与顺序/dn 无关', () {
      final fill = clipboardMagnetFill(
        clipboardText:
            'magnet:?xt=urn:btih:$_h1&dn=a\n'
            'magnet:?xt=urn:btih:$_h2\n'
            'magnet:?xt=urn:btih:${_h1.toLowerCase()}&dn=b',
        currentInput: '',
        handledSignature: null,
      );
      expect(fill, isNotNull);
      expect(fill!.links.length, 2);
      expect(
        fill.signature,
        magnetLinksSignature([
          'magnet:?xt=urn:btih:$_h2&dn=别的',
          'magnet:?xt=urn:btih:$_h1',
        ]),
      );
    });

    test('已处理签名不重复填，剪贴板变了才再填', () {
      final handled = magnetLinksSignature(['magnet:?xt=urn:btih:$_h1']);
      expect(
        clipboardMagnetFill(
          clipboardText: 'magnet:?xt=urn:btih:$_h1&dn=换个名字',
          currentInput: '',
          handledSignature: handled,
        ),
        isNull,
      );
      final changed = clipboardMagnetFill(
        clipboardText: 'magnet:?xt=urn:btih:$_h1\nmagnet:?xt=urn:btih:$_h2',
        currentInput: '',
        handledSignature: handled,
      );
      expect(changed, isNotNull);
      expect(changed!.links.length, 2);
    });
  });

  group('种子文件解析', () {
    test('infohash = info 段原始字节 SHA-1，名字进 dn', () {
      final (file, info) = _makeTorrent();
      final parsed = parseTorrentFile(file);
      expect(parsed.infoHash, crypto.sha1.convert(info).toString());
      expect(parsed.name, '测试影片 ABC-123');
      expect(
        parsed.magnetUrl,
        startsWith('magnet:?xt=urn:btih:${parsed.infoHash.toUpperCase()}'),
      );
      expect(parsed.magnetUrl, contains('&dn='));
    });

    test('解析不了诚实报错', () {
      expect(
        () => parseTorrentFile(const []),
        throwsA(isA<TorrentParseException>()),
      );
      expect(
        () => parseTorrentFile(utf8.encode('这不是种子')),
        throwsA(isA<TorrentParseException>()),
      );
      // 缺 info 段
      expect(
        () => parseTorrentFile([
          ...ascii.encode('d'),
          ..._bstr('announce'),
          ..._bstr('udp://x'),
          ...ascii.encode('e'),
        ]),
        throwsA(
          predicate<TorrentParseException>((e) => e.message.contains('info')),
        ),
      );
      // 纯 v2（info 无 pieces）
      expect(
        () => parseTorrentFile([
          ...ascii.encode('d'),
          ..._bstr('info'),
          ...ascii.encode('d'),
          ..._bstr('meta version'),
          ...ascii.encode('i2e'),
          ..._bstr('name'),
          ..._bstr('v2种子'),
          ...ascii.encode('e'),
          ...ascii.encode('e'),
        ]),
        throwsA(
          predicate<TorrentParseException>((e) => e.message.contains('v2')),
        ),
      );
      // 截断
      final (file, _) = _makeTorrent();
      expect(
        () => parseTorrentFile(file.sublist(0, file.length - 5)),
        throwsA(isA<TorrentParseException>()),
      );
    });
  });

  group('离线页', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    CloudPan115OfflinePage page({
      String? clipboard,
      Future<Pan115SubmitResult> Function(String)? submit,
      Pan115TorrentScanner? scan,
    }) {
      return CloudPan115OfflinePage(
        loadTasks: () async => const [],
        loadQuota: () async => null,
        searchFiles: (_) async => const [],
        readClipboard: () async => clipboard,
        submitMagnet: submit ?? (_) async => const Pan115SubmitResult(ok: true),
        scanTorrents:
            scan ??
            () async => const TorrentDirScan(
              directoryPath: '/storage/emulated/0/MYTV/种子',
              directoryExists: true,
              hasAccess: true,
              files: [],
              skippedProcessed: 0,
            ),
      );
    }

    testWidgets('剪贴板自动填，提交成功自动清框', (tester) async {
      final submitted = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: page(
            clipboard: 'magnet:?xt=urn:btih:$_h1',
            submit: (url) async {
              submitted.add(url);
              return const Pan115SubmitResult(ok: true);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('pan115-magnet-input')),
      );
      expect(field.controller!.text, contains(_h1));
      await tester.tap(find.byKey(const ValueKey('pan115-magnet-submit')));
      await tester.pumpAndSettle();
      expect(submitted.length, 1);
      expect(field.controller!.text, isEmpty);
    });

    testWidgets('提交全部失败保留输入框内容', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: page(
            clipboard: 'magnet:?xt=urn:btih:$_h1',
            submit: (_) async => throw Exception('boom'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pan115-magnet-submit')));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('pan115-magnet-input')),
      );
      expect(field.controller!.text, contains(_h1));
      expect(find.textContaining('成功 0 / 共 1'), findsOneWidget);
    });

    testWidgets('已处理过的剪贴板磁力不再自动填', (tester) async {
      SharedPreferences.setMockInitialValues({
        ClipboardMagnetHandled.prefsKey: magnetLinksSignature([
          'magnet:?xt=urn:btih:$_h1',
        ]),
      });
      await tester.pumpWidget(
        MaterialApp(home: page(clipboard: 'magnet:?xt=urn:btih:$_h1')),
      );
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('pan115-magnet-input')),
      );
      expect(field.controller!.text, isEmpty);
    });

    testWidgets('进页自动扫种子目录：新种子自动提交，坏种子如实报错', (tester) async {
      final (torrent, info) = _makeTorrent();
      final submitted = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: page(
            submit: (url) async {
              submitted.add(url);
              return const Pan115SubmitResult(ok: true);
            },
            scan: () async => TorrentDirScan(
              directoryPath: '/storage/emulated/0/MYTV/种子',
              directoryExists: true,
              hasAccess: true,
              skippedProcessed: 3,
              files: [
                TorrentScanFile(
                  name: 'abc.torrent',
                  bytes: torrent,
                  signature: 'sig-good',
                ),
                const TorrentScanFile(
                  name: 'bad.torrent',
                  bytes: [1, 2, 3],
                  signature: 'sig-bad',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(submitted.length, 1);
      expect(
        submitted.single,
        contains(crypto.sha1.convert(info).toString().toUpperCase()),
      );
      expect(
        find.byKey(const ValueKey('pan115-torrent-result-0')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('pan115-torrent-result-1')),
        findsOneWidget,
      );
      expect(find.textContaining('已处理跳过 3'), findsOneWidget);
      // 处理过的文件签名记进表，下次扫描跳过。
      final processed = await ProcessedTorrentFiles.read();
      expect(processed, containsAll(['sig-good', 'sig-bad']));
    });

    testWidgets('种子目录没权限：如实提示并给获取权限按钮', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: page(
            scan: () async => const TorrentDirScan(
              directoryPath: '/storage/emulated/0/MYTV/种子',
              directoryExists: false,
              hasAccess: false,
              files: [],
              skippedProcessed: 0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('需要全部文件访问权限'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('pan115-torrent-permission')),
        findsOneWidget,
      );
    });
  });
}
