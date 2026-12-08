import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/actress/actress_avatar.dart';
import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/widgets/home/home_media_card.dart';

/// 12.72 女优头像批：站点女优 folder 卡封面为空时按名走头像候选链
/// （成功账→JavDB 同名→潮流同名），普通卡/分类 folder 卡不补。
void main() {
  DramaSiteItem item({String kind = 'folder', String category = '女优'}) =>
      DramaSiteItem(
        id: 'x',
        title: '仲間あずみ',
        cover: '',
        kind: kind,
        category: category,
      );

  test('isActressFolder 只认女优目录卡', () {
    expect(item().isActressFolder, isTrue);
    expect(item(category: '女優').isActressFolder, isTrue);
    expect(item(category: 'actress').isActressFolder, isTrue);
    expect(item(category: '分类').isActressFolder, isFalse);
    expect(item(category: '影片主题').isActressFolder, isFalse);
    expect(item(kind: '', category: '女优').isActressFolder, isFalse);
  });

  MediaItem media({String actressAvatarName = ''}) => MediaItem(
    id: 'm1',
    title: '仲間あずみ',
    cover: '',
    author: '',
    badge: '',
    ep: '88 部 · 封面空',
    kind: 'film',
    categoryLabel: '女优',
    actressAvatarName: actressAvatarName,
  );

  testWidgets('女优卡空封面走头像候选链', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 120,
            height: 168,
            child: StoryCover(
              item: media(actressAvatarName: '仲間あずみ'),
              cacheWidth: 120,
            ),
          ),
        ),
      ),
    );
    final avatar = tester.widget<ActressAvatarImage>(
      find.byType(ActressAvatarImage),
    );
    expect(avatar.name, '仲間あずみ');
    expect(avatar.lookup, isTrue);
  });

  testWidgets('普通卡空封面不走头像链、只出首字占位', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 120,
            height: 168,
            child: StoryCover(item: media(), cacheWidth: 120),
          ),
        ),
      ),
    );
    expect(find.byType(ActressAvatarImage), findsNothing);
    expect(find.text('仲'), findsOneWidget);
  });

  test('copyWith 保留 actressAvatarName', () {
    final copied = media(actressAvatarName: '仲間あずみ').copyWith(title: 'x');
    expect(copied.actressAvatarName, '仲間あずみ');
  });
}
