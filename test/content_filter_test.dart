import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/services/content_filter.dart';
import 'package:fqapp/services/drama_site_content.dart';

MediaItem item(
  String title, {
  String id = '1',
  String author = '',
  String ep = '',
}) => MediaItem(
  id: id,
  title: title,
  cover: '',
  author: author,
  badge: '',
  ep: ep,
  kind: 'film',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('内容过滤判定', () {
    test('空名单零影响', () {
      expect(
        ContentFilter.verdictForItem(
          const ContentFilterConfig(),
          item('FC2-PPV-1234567 任意标题'),
        ),
        ContentFilterVerdict.keep,
      );
    });

    test('关键词命中隐藏，大小写不敏感', () {
      const config = ContentFilterConfig(keywords: ['VR']);
      expect(
        ContentFilter.verdictForItem(config, item('vr 作品')),
        ContentFilterVerdict.hide,
      );
      expect(
        ContentFilter.verdictForItem(config, item('普通作品')),
        ContentFilterVerdict.keep,
      );
    });

    test('番号前缀整厂牌屏蔽', () {
      const config = ContentFilterConfig(codePrefixes: ['FC2', 'siro']);
      expect(
        ContentFilter.verdictForItem(config, item('FC2-PPV-1234567')),
        ContentFilterVerdict.hide,
      );
      expect(
        ContentFilter.verdictForItem(config, item('SIRO-4567 素人')),
        ContentFilterVerdict.hide,
      );
      expect(
        ContentFilter.verdictForItem(config, item('SSIS-001')),
        ContentFilterVerdict.keep,
      );
    });

    test('女优异体字归一匹配', () {
      const config = ContentFilterConfig(actresses: ['泽村丽子']);
      expect(
        ContentFilter.verdictForItem(config, item('作品', author: '澤村麗子')),
        ContentFilterVerdict.hide,
      );
      expect(
        ContentFilter.verdictForItem(config, item('桜 空 作品')),
        ContentFilterVerdict.keep,
      );
      const config2 = ContentFilterConfig(actresses: ['樱空']);
      expect(
        ContentFilter.verdictForItem(config2, item('桜 空 作品')),
        ContentFilterVerdict.hide,
      );
    });

    test('最短时长：已知短于阈值命中，未知不误伤', () {
      const config = ContentFilterConfig(minDurationMinutes: 60);
      expect(
        ContentFilter.verdictForItem(config, item('短片', ep: '30分钟')),
        ContentFilterVerdict.hide,
      );
      expect(
        ContentFilter.verdictForItem(config, item('长片', ep: '2:05:30')),
        ContentFilterVerdict.keep,
      );
      expect(
        ContentFilter.verdictForItem(config, item('无时长', ep: 'HD')),
        ContentFilterVerdict.keep,
      );
    });

    test('已看隐藏', () {
      const config = ContentFilterConfig(hideWatched: true);
      expect(
        ContentFilter.verdictForItem(
          config,
          item('看过', id: 'a'),
          watchedIds: {'a'},
        ),
        ContentFilterVerdict.hide,
      );
      expect(
        ContentFilter.verdictForItem(
          config,
          item('没看', id: 'b'),
          watchedIds: {'a'},
        ),
        ContentFilterVerdict.keep,
      );
    });

    test('弱化模式命中不隐藏，列表保留占位', () {
      const config = ContentFilterConfig(keywords: ['广告'], weaken: true);
      expect(
        ContentFilter.verdictForItem(config, item('广告片')),
        ContentFilterVerdict.weaken,
      );
      expect(
        ContentFilter.visibleItems(config, [item('广告片'), item('正片')]),
        hasLength(2),
      );
    });

    test('总开关关全部不生效', () {
      const config = ContentFilterConfig(enabled: false, keywords: ['广告']);
      expect(
        ContentFilter.verdictForItem(config, item('广告片')),
        ContentFilterVerdict.keep,
      );
    });

    test('站点条目列表过滤', () {
      const config = ContentFilterConfig(codePrefixes: ['LUXU']);
      final items = [
        const DramaSiteItem(id: '1', title: 'LUXU-123', cover: ''),
        const DramaSiteItem(id: '2', title: 'SSIS-001', cover: ''),
      ];
      expect(ContentFilter.visibleSiteItems(config, items), hasLength(1));
    });

    test('时长解析各形态', () {
      expect(parseDurationMinutes('120分钟'), 120);
      expect(parseDurationMinutes('1小时30分'), 90);
      expect(parseDurationMinutes('95min'), 95);
      expect(parseDurationMinutes('2:05:30'), 125);
      expect(parseDurationMinutes('45:30'), 45);
      expect(parseDurationMinutes('HD'), isNull);
    });
  });

  group('内容过滤持久化', () {
    setUp(() => ContentFilterPreferences.instance.resetForTest());

    test('保存后重启仍在', () async {
      SharedPreferences.setMockInitialValues({});
      await ContentFilterPreferences.instance.load();
      await ContentFilterPreferences.instance.set(
        const ContentFilterConfig(
          keywords: ['广告'],
          codePrefixes: ['FC2'],
          actresses: ['泽村丽子'],
          minDurationMinutes: 60,
          hideWatched: true,
          weaken: true,
        ),
      );
      ContentFilterPreferences.instance.resetForTest();
      await ContentFilterPreferences.instance.load();
      final config = ContentFilterPreferences.instance.config.value;
      expect(config.keywords, ['广告']);
      expect(config.codePrefixes, ['FC2']);
      expect(config.actresses, ['泽村丽子']);
      expect(config.minDurationMinutes, 60);
      expect(config.hideWatched, isTrue);
      expect(config.weaken, isTrue);
    });
  });
}
