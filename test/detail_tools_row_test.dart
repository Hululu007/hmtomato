import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/widgets/detail/detail_tools_row.dart';

void main() {
  group('DetailToolsRow', () {
    late bool shared;
    late bool copied;
    late bool refreshed;
    late bool? purifyChanged;

    Future<void> pump(
      WidgetTester tester, {
      String shareText = '标题（ABC-123）',
      String copyText = '标题（ABC-123）',
      bool purifyEnabled = true,
    }) async {
      shared = false;
      copied = false;
      refreshed = false;
      purifyChanged = null;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DetailToolsRow(
              shareText: shareText,
              copyText: copyText,
              onShare: () => shared = true,
              onCopy: () => copied = true,
              onRefresh: () => refreshed = true,
              purifyEnabled: purifyEnabled,
              onPurifyChanged: (value) => purifyChanged = value,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('四个动作齐全', (tester) async {
      await pump(tester);
      expect(find.byKey(const ValueKey('detail-tools-row')), findsOneWidget);
      expect(find.text('分享'), findsOneWidget);
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('刷新'), findsOneWidget);
      expect(find.text('净化'), findsOneWidget);
    });

    testWidgets('点分享 / 复制 / 刷新触发回调', (tester) async {
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('detail-tools-share')));
      await tester.tap(find.byKey(const ValueKey('detail-tools-copy')));
      await tester.tap(find.byKey(const ValueKey('detail-tools-refresh')));
      await tester.pump();
      expect(shared, isTrue);
      expect(copied, isTrue);
      expect(refreshed, isTrue);
    });

    testWidgets('分享文案为空时分享按钮不可点', (tester) async {
      await pump(tester, shareText: '', copyText: '');
      await tester.tap(find.byKey(const ValueKey('detail-tools-share')));
      await tester.tap(find.byKey(const ValueKey('detail-tools-copy')));
      await tester.pump();
      expect(shared, isFalse);
      expect(copied, isFalse);
    });

    testWidgets('点净化文案切换开关回调', (tester) async {
      await pump(tester, purifyEnabled: true);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      await tester.tap(find.text('净化'));
      await tester.pump();
      expect(purifyChanged, isFalse);

      await pump(tester, purifyEnabled: false);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      await tester.tap(find.text('净化'));
      await tester.pump();
      expect(purifyChanged, isTrue);
    });
  });
}
