import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/idj_plugin_store.dart';

void main() {
  final base = Uri.parse('https://example.com/idj/sub?token=x');

  test('data 包裹订阅解析', () {
    final sub = IdjPluginStore.parseSubscriptionJson({
      'title': '订阅源',
      'data': {
        'plugins': [
          {'id': 'a', 'title': '插件A', 'version': '1.0', 'url': 'a/manifest.json'},
        ],
      },
    }, base);
    expect(sub.name, '订阅源');
    expect(sub.plugins.single.name, '插件A');
    expect(sub.plugins.single.manifestUrl,
        'https://example.com/idj/a/manifest.json');
  });

  test('items 列表 + downloadUrl 解析', () {
    final sub = IdjPluginStore.parseSubscriptionJson({
      'items': [
        {'id': 'b', 'name': '插件B', 'downloadUrl': 'https://cdn.example.com/b.idjplugin'},
      ],
    }, base);
    expect(sub.plugins.single.manifestUrl,
        'https://cdn.example.com/b.idjplugin');
  });

  test('interpretText 识别 data 订阅', () async {
    final store = IdjPluginStore();
    final r = await store.interpretText(
      '{"data":[{"id":"c","name":"插件C","manifest":"c.json"}]}',
      baseUri: base,
    );
    expect(r.kind, IdjInterpretKind.subscription);
    expect(r.subscription!.plugins.single.id, 'c');
  });
}
