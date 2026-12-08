import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/js_catvod_runtime.dart';
import 'package:fqapp/services/js_spider_package.dart';
import 'package:fqapp/services/js_xptv_runtime.dart';

void main() {
  group('猫源 driver 集成形态', () {
    test('路由驱动带 Node 垫片、setResult 回传与诊断 catch', () {
      final driver = buildCatVodDriverScript(
        script: 'globalThis.x = {meta:{key:"jable"}, api:async app=>{}};',
        siteKey: 'jable',
        route: '/home',
      );
      // Node 核心垫片在 prelude 之后、用户脚本之前
      expect(driver, contains('EventEmitter'));
      expect(
        driver.indexOf('EventEmitter'),
        lessThan(driver.indexOf('globalThis.x')),
      );
      // async 结果经 setResult 回传，抛错经 __jsError 带诊断
      expect(driver, contains('setResult(res === undefined ? {} : res)'));
      expect(driver, contains('__jsError'));
      // 选站查 module.exports，注入 server/db stub
      expect(driver, contains('module.exports'));
      expect(driver, contains('messageToDart'));
      expect(driver, contains('await site.api(app, { db: db })'));
      // 找不到站报已枚举清单，不静默空
      expect(driver, contains('已枚举'));
    });

    test('枚举驱动整包扫描回传站单', () {
      final driver = buildCatVodEnumerateScript(script: '// bundle');
      expect(driver, contains('collectSites()'));
      expect(driver, contains('setResult(out)'));
      expect(driver, contains('没枚举到站点'));
    });

    test('无垫片模式不拼 prelude 与 Node 垫片', () {
      final driver = buildCatVodDriverScript(
        script: '// s',
        siteKey: '',
        route: '/home',
        withPrelude: false,
      );
      expect(driver, isNot(contains('EventEmitter')));
    });
  });

  group('XPTV 单站蜘蛛形态', () {
    const spider = '''
const cheerio = createCheerio();
async function getConfig(){ return jsonify({title:'t', tabs:[]}); }
async function getCards(ext){ return jsonify({list:[]}); }
async function getTracks(ext){ return jsonify({list:[]}); }
async function getPlayinfo(ext){ return jsonify({urls:[]}); }
async function search(ext){ return jsonify({list:[]}); }
''';

    test('analyzeJsSpider 认 xptv 形态且不报 cheerio 缺口', () {
      final pkg = analyzeJsSpider(spider);
      expect(pkg.form, JsSpiderForm.xptv);
      expect(pkg.formLabel, 'XPTV 单站蜘蛛');
      expect(pkg.runtimeNote, isEmpty);
      expect(looksLikeXptvSpider(spider), isTrue);
    });

    test('路由型接口不报 Node/cheerio 缺口（已有垫片）', () {
      final pkg = analyzeJsSpider(
        "const c = require('node:crypto'); const ch = require('cheerio');"
        "globalThis.a = {meta:{key:'a',name:'A'}, api: async app => { app.post('/home', async () => ({})); }};",
      );
      expect(pkg.form, JsSpiderForm.catvodServer);
      expect(pkg.runtimeNote, isEmpty);
    });

    test('XPTV 驱动 setResult 回传与诊断 catch', () {
      final driver = buildXptvDriverScript(
        script: spider,
        action: 'getConfig',
      );
      expect(driver, contains('setResult'));
      expect(driver, contains('__jsError'));
      expect(driver, contains('createCheerio'));
    });

    test('猫源取网剥压缩头且 CF/空体显式报错（Jable 分类残缺根因）', () {
      final driver = buildCatVodDriverScript(
        script: 'globalThis.x = {meta:{key:"jable"}, api:async app=>{}};',
        siteKey: 'jable',
        route: '/home',
      );
      // 手动 Accept-Encoding 让 OkHttp 关透明解压回乱码，必须剥掉
      expect(driver, contains("lk === 'accept-encoding'"));
      expect(driver, contains("lk === 'connection'"));
      // CF 标记与空体不再静默当空页解析
      expect(driver, contains('站点被 Cloudflare 盾挡住'));
      expect(driver, contains('请求失败（宿主返回空）'));
      final xptv = buildXptvDriverScript(script: spider, action: 'getConfig');
      expect(xptv, contains("lk === 'accept-encoding'"));
      expect(xptv, contains('站点被 Cloudflare 盾挡住'));
    });

    test('xptvCategories 抽 tabs 的 name/ext', () {
      final cats = xptvCategories({
        'tabs': [
          {
            'name': '热门',
            'ext': {'id': 'hot'},
          },
          {'name': '最新'},
        ],
      });
      expect(cats.length, 2);
      expect(cats.first['name'], '热门');
      expect((cats.first['ext'] as Map)['id'], 'hot');
    });
  });
}
