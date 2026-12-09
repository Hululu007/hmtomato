import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;

import 'package:fqapp/services/page_purify.dart';

void main() {
  group('PagePurify.classifyElement', () {
    dom(String html) => html_parser.parse(html).body!;

    test('广告关键词节点移除，正文节点保留', () {
      final doc = dom(
        '<div class="ad-banner">买一送一</div>'
        '<div class="content">正文正文正文正文正文</div>',
      );
      final ad = doc.querySelector('.ad-banner')!;
      final content = doc.querySelector('.content')!;
      expect(
        PagePurify.classifyElement(ad).reason,
        PurifyReason.adKeyword,
      );
      expect(PagePurify.classifyElement(content).keep, isTrue);
    });

    test('短词 ad 只按 token 命中，不误伤 header/load', () {
      final doc = dom(
        '<div class="header">头部</div><div class="download">下载区</div>',
      );
      expect(
        PagePurify.classifyElement(doc.querySelector('.header')!).keep,
        isTrue,
      );
      expect(
        PagePurify.classifyElement(doc.querySelector('.download')!).keep,
        isTrue,
      );
    });

    test('白名单优先：article 标签与正文类名即使带可疑词也不删', () {
      final doc = dom(
        '<article class="ad-banner">正文正文</article>'
        '<div class="ad article-body">正文正文正文</div>',
      );
      expect(
        PagePurify.classifyElement(doc.querySelector('article')!).keep,
        isTrue,
      );
      expect(
        PagePurify.classifyElement(
          doc.querySelector('.article-body')!,
        ).keep,
        isTrue,
      );
    });

    test('隐藏节点与广告投放域名 iframe 移除', () {
      final doc = dom(
        '<div style="display:none">藏起来的</div>'
        '<iframe src="https://googleads.g.doubleclick.net/page"></iframe>'
        '<iframe src="https://player.example.com/embed/1"></iframe>',
      );
      final divs = doc.querySelectorAll('div');
      expect(
        PagePurify.classifyElement(divs.first).reason,
        PurifyReason.hidden,
      );
      final iframes = doc.querySelectorAll('iframe');
      expect(
        PagePurify.classifyElement(iframes[0]).reason,
        PurifyReason.adNetwork,
      );
      expect(PagePurify.classifyElement(iframes[1]).keep, isTrue);
    });

    test('fixed 悬浮层无正文移除，有正文保留', () {
      final doc = dom(
        '<div style="position:fixed;top:0">点我</div>'
        '<div style="position:fixed;top:0">这是一段超过四十字的悬浮正文内容，用来验证有正文的悬浮层不会被净化删掉的情形，请保留这一段不要删掉</div>',
      );
      final divs = doc.querySelectorAll('div');
      expect(
        PagePurify.classifyElement(divs[0]).reason,
        PurifyReason.overlay,
      );
      expect(PagePurify.classifyElement(divs[1]).keep, isTrue);
    });

    test('空壳 div 移除，带图 div 保留', () {
      final doc = dom(
        '<div class="spacer"></div>'
        '<div><img src="https://example.com/a.jpg"></div>',
      );
      final divs = doc.querySelectorAll('div');
      expect(
        PagePurify.classifyElement(divs[0]).reason,
        PurifyReason.empty,
      );
      expect(PagePurify.classifyElement(divs[1]).keep, isTrue);
    });

    test('链接农场只在激进档移除', () {
      const html =
          '<div><a href="/a">链接一</a><a href="/b">链接二</a></div>';
      final doc = dom(html);
      final el = doc.querySelector('div')!;
      expect(PagePurify.classifyElement(el).keep, isTrue);
      expect(
        PagePurify.classifyElement(
          el,
          config: PagePurifyConfig.aggressiveDefaults,
        ).reason,
        PurifyReason.linkFarm,
      );
    });

    test('小横幅图只在激进档移除', () {
      const html =
          '<img width="728" height="90" src="https://example.com/b.jpg">';
      final doc = dom(html);
      final el = doc.querySelector('img')!;
      expect(PagePurify.classifyElement(el).keep, isTrue);
      expect(
        PagePurify.classifyElement(
          el,
          config: PagePurifyConfig.aggressiveDefaults,
        ).reason,
        PurifyReason.tinyBanner,
      );
    });

    test('开关关闭时全部保留', () {
      final doc = dom('<div class="ad-banner">买一送一</div>');
      final el = doc.querySelector('div')!;
      expect(
        PagePurify.classifyElement(
          el,
          config: const PagePurifyConfig(enabled: false),
        ).keep,
        isTrue,
      );
    });
  });

  group('PagePurify.purifyDocument / purifyHtml', () {
    test('端到端：广告 div 消失，正文保留，汇总计数对得上', () {
      const html =
          '<html><body>'
          '<div class="ad-banner">买一送一</div>'
          '<article>正文正文正文正文</article>'
          '<div style="display:none">藏起来的</div>'
          '</body></html>';
      final doc = html_parser.parse(html);
      final report = PagePurify.purifyDocument(doc);
      expect(report.removed, 2);
      expect(report.removedFor(PurifyReason.adKeyword), 1);
      expect(report.removedFor(PurifyReason.hidden), 1);
      expect(doc.body!.text, contains('正文正文'));
      expect(doc.body!.text, isNot(contains('买一送一')));
    });

    test('purifyHtml 返回净化后的 body 内层 HTML', () {
      const html =
          '<div class="popup">弹窗广告</div><p>正文段落</p>';
      final cleaned = PagePurify.purifyHtml(html);
      expect(cleaned, isNot(contains('弹窗广告')));
      expect(cleaned, contains('正文段落'));
    });

    test('开关关闭时 purifyDocument 不删节点', () {
      final doc = html_parser.parse(
        '<div class="ad-banner">买一送一</div>',
      );
      final report = PagePurify.purifyDocument(
        doc,
        config: const PagePurifyConfig(enabled: false),
      );
      expect(report.removed, 0);
      expect(doc.body!.text, contains('买一送一'));
    });
  });

  group('PagePurifyPreferences', () {
    tearDown(PagePurifyPreferences.resetForTest);

    test('默认开；applyStored(false) 关；reset 回默认', () {
      expect(PagePurifyPreferences.enabled.value, isTrue);
      PagePurifyPreferences.applyStored(false);
      expect(PagePurifyPreferences.enabled.value, isFalse);
      PagePurifyPreferences.resetForTest();
      expect(PagePurifyPreferences.enabled.value, isTrue);
    });
  });
}
