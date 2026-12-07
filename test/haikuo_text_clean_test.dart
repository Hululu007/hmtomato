import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/hiker/haikuo_text_clean.dart';

/// 2026-12-08 用户令：部分海阔站点规则的详情页「简介显示成乱码代码」。
///
/// 这里把规则里真会遇到的几种乱码形态钉死：字面量转义、URL 编码、整段
/// base64、两层实体、没剥的标签/脚本、GBK 被当 latin1 解——每一种都要
/// 还原成人话，而**正常中文简介必须一个字都不改**（误伤比不修更糟）。
void main() {
  group('海阔文本清洗', () {
    test('字面量 \\u 转义还原成中文', () {
      expect(cleanHaikuoText(r'\u5267\u60c5\u4ecb\u7ecd'), '剧情介绍');
    });

    test('字面量 \\x 字节流按 UTF-8 还原', () {
      // 「剧情」的 UTF-8 字节：E5 89 A7 E6 83 85
      expect(
        cleanHaikuoText(r'\xE5\x89\xA7\xE6\x83\x85'),
        '剧情',
      );
    });

    test('整段 URL 编码还原', () {
      expect(
        cleanHaikuoText(
          '%E5%89%A7%E6%83%85%E4%BB%8B%E7%BB%8D',
        ),
        '剧情介绍',
      );
    });

    test('整段 base64 还原', () {
      final encoded = base64Encode(utf8.encode('剧情介绍'));
      expect(cleanHaikuoText(encoded), '剧情介绍');
    });

    test('两层 HTML 实体解干净', () {
      expect(cleanHaikuoText('&amp;nbsp;剧情&amp;nbsp;介绍'), '剧情 介绍');
      expect(cleanHaikuoText('&amp;#x5267;&amp;#x60C5;'), '剧情');
    });

    test('没剥的标签与脚本片段剥掉', () {
      expect(
        cleanHaikuoText('<div class="d">剧情<b>介绍</b></div>'),
        '剧情介绍',
      );
      expect(
        cleanHaikuoText('<script>var a=1</script>正文简介'),
        '正文简介',
      );
    });

    test('GBK 被当 latin1 解的乱码还原回中文', () {
      expect(
        cleanHaikuoText('¾çÇé½éÉÜ»áÔõÃ´Ñù'),
        '剧情介绍会怎么样',
      );
    });

    test('正常中文简介一个字不改', () {
      const normal = '这部剧讲的是一个普通人的故事，节奏偏慢，但细节很足。';
      expect(cleanHaikuoText(normal), normal);
      expect(cleanHaikuoRichText(normal), normal);
    });

    test('正常英文/带百分号的行不被误当作编码', () {
      expect(cleanHaikuoText('100% worth watching'), '100% worth watching');
    });

    test('整段是 JS 代码时不显示（不把脚本当简介铺出来）', () {
      const code = 'function playFn(input){ var u = input.url; return u + "?token=" + md5(u); }';
      expect(cleanHaikuoRichText(code), '');
      // 但英文正经简介照留
      const english =
          'A slow-burn story about an ordinary man and the small choices that change everything.';
      expect(cleanHaikuoRichText(english), english);
    });

    test('简介正文保留换行，标题压成一行', () {
      const raw = '第一段\n\n\n第二段';
      expect(cleanHaikuoRichText(raw), '第一段\n\n第二段');
      expect(cleanHaikuoText('剧情  介绍'), '剧情 介绍');
    });
  });
}
