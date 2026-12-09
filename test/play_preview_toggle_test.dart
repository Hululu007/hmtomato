import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/film_strip_preview_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FilmStripPreviewPreferences.instance.resetForTest();
  });

  test('播放预览默认开', () async {
    SharedPreferences.setMockInitialValues({});
    await FilmStripPreviewPreferences.instance.load();
    expect(FilmStripPreviewPreferences.instance.loaded, isTrue);
    expect(FilmStripPreviewPreferences.instance.enabled.value, isTrue);
  });

  test('关掉持久化，重启仍关', () async {
    SharedPreferences.setMockInitialValues({});
    await FilmStripPreviewPreferences.instance.load();
    await FilmStripPreviewPreferences.instance.set(false);
    expect(FilmStripPreviewPreferences.instance.enabled.value, isFalse);

    FilmStripPreviewPreferences.instance.resetForTest();
    await FilmStripPreviewPreferences.instance.load();
    expect(FilmStripPreviewPreferences.instance.enabled.value, isFalse);
  });

  test('旧胶片轮播开关值沿用不丢', () async {
    SharedPreferences.setMockInitialValues({
      'film_strip_preview_enabled': false,
    });
    await FilmStripPreviewPreferences.instance.load();
    expect(FilmStripPreviewPreferences.instance.enabled.value, isFalse);
  });
}
