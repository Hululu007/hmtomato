import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_nav_avatar.dart';
import 'package:fqapp/widgets/editable_bottom_nav_bar.dart';

void main() {
  test('轮换下标循环、空名单回落', () {
    expect(actressNavAvatarIndex(0, 0), -1);
    expect(actressNavAvatarIndex(0, 3), 0);
    expect(actressNavAvatarIndex(4, 3), 1);
  });

  test('演员库未解锁不用头像图标、解锁才挂', () {
    Widget builder(Widget f) => const SizedBox(key: Key('avatar'));
    final locked = bottomNavTabDef(
      'actress',
      actressUnlocked: false,
      actressIconBuilder: builder,
    );
    final unlocked = bottomNavTabDef(
      'actress',
      actressUnlocked: true,
      actressIconBuilder: builder,
    );
    expect(locked.iconBuilder, isNull);
    expect(unlocked.iconBuilder, isNotNull);
  });

  testWidgets('无头像数据回落原图标', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ActressNavAvatarIcon(
          fallback: const Icon(Icons.people, key: Key('fb')),
          loader: () async => const [],
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('fb')), findsOneWidget);
  });
}
