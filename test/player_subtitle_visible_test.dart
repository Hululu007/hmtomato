import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/player_menu_preferences.dart';
import 'package:fqapp/services/player_tracks.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PlayerMenuPreferences.resetForTest();
  });

  test('没存过时字幕显示默认开', () async {
    await PlayerMenuPreferences.loadAll();
    expect(PlayerMenuPreferences.subtitleVisible.value, isTrue);
  });

  test('关掉后落盘，再读仍是关（已关过的用户不强改）', () async {
    await PlayerMenuPreferences.loadAll();
    await PlayerMenuPreferences.setSubtitleVisible(false);
    expect(PlayerMenuPreferences.subtitleVisible.value, isFalse);
    PlayerMenuPreferences.resetForTest();
    await PlayerMenuPreferences.loadAll();
    expect(PlayerMenuPreferences.subtitleVisible.value, isFalse);
  });

  test('重新打开落盘后读回开', () async {
    await PlayerMenuPreferences.loadAll();
    await PlayerMenuPreferences.setSubtitleVisible(false);
    await PlayerMenuPreferences.setSubtitleVisible(true);
    PlayerMenuPreferences.resetForTest();
    await PlayerMenuPreferences.loadAll();
    expect(PlayerMenuPreferences.subtitleVisible.value, isTrue);
  });

  group('pickDefaultEmbeddedSubtitleTrack', () {
    test('中文语言优先', () {
      const tracks = [
        PlayerTrackInfo(id: '1', label: 'English', language: 'en'),
        PlayerTrackInfo(id: '2', label: '中文', language: 'zh'),
      ];
      expect(pickDefaultEmbeddedSubtitleTrack(tracks)?.id, '2');
    });

    test('名含简体次选，无中文取第一条', () {
      const tracks = [
        PlayerTrackInfo(id: '1', label: 'English', language: 'en'),
        PlayerTrackInfo(id: '2', label: '简体中文', language: 'und'),
      ];
      expect(pickDefaultEmbeddedSubtitleTrack(tracks)?.id, '2');
      const noChinese = [
        PlayerTrackInfo(id: '1', label: 'English', language: 'en'),
        PlayerTrackInfo(id: '2', label: 'Français', language: 'fr'),
      ];
      expect(pickDefaultEmbeddedSubtitleTrack(noChinese)?.id, '1');
    });

    test('外挂轨跳过，空表回 null', () {
      const tracks = [
        PlayerTrackInfo(
          id: 'e',
          label: '外挂',
          formatId: 'ext:https://example.com/a.srt',
        ),
      ];
      expect(pickDefaultEmbeddedSubtitleTrack(tracks), isNull);
      expect(pickDefaultEmbeddedSubtitleTrack([]), isNull);
    });
  });
}
