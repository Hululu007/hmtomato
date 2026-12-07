import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/hiker/haikuo_directive.dart';
import 'package:fqapp/hiker/haikuo_text_clean.dart';

void main() {
  // 用户截图里那段（开头部分，含中文常量，所以老的「无中文才算代码」判据漏掉它）。
  const shot =
      '::简介 {var show=storage0.getItem(m,"0");var title=findItem(m).title;'
      'var re=/(.*?>).+g;var exp="展开";var ret="收起";if(show=="1"){up}}';

  test('截图上那种 ::简介 {JS} 整段剥掉，不留一个 var', () {
    final out = cleanHaikuoRichText(shot);
    expect(out.contains('var '), isFalse);
    expect(out.contains('storage0'), isFalse);
    expect(out.contains('findItem'), isFalse);
    expect(out.contains('展开'), isFalse);
  });

  test('块内有内容串时能救出来', () {
    const raw = "::简介 {var a=1;var b=a+1;'<div>这个女人叫小美，住在海边</div>'}";
    final out = cleanHaikuoRichText(raw);
    expect(out.contains('这个女人叫小美'), isTrue);
    expect(out.contains('var a'), isFalse);
  });

  test('没有花括号的 ::标签 只去标签，保留文本', () {
    expect(stripHaikuoDirectiveBlocks('::简介 一位护士的夜班故事'),
        contains('一位护士的夜班故事'));
    expect(stripHaikuoDirectiveBlocks('::简介 一位护士的夜班故事'),
        isNot(contains('::')));
  });

  test('普通双冒号不误伤', () {
    expect(stripHaikuoDirectiveBlocks('更新时间 12::30 播到 14::00'),
        '更新时间 12::30 播到 14::00');
    expect(stripHaikuoDirectiveBlocks('https://a.com/b::c'), contains('a.com'));
  });

  test('嵌套花括号能配平', () {
    const raw = "::简介 {if(x){var y='<b>简介正文在这里</b>'}}";
    final out = stripHaikuoDirectiveBlocks(raw);
    expect(out.contains('简介正文在这里'), isTrue);
    expect(out.contains('if(x)'), isFalse);
  });

  test('未闭合的块整段丢弃，不退化成代码', () {
    final out = stripHaikuoDirectiveBlocks('::简介 {var a=1;var b=2;');
    expect(out.contains('var'), isFalse);
  });

  test('含中文的规则脚本判为脚本（老判据漏的就是这种）', () {
    expect(looksLikeHaikuoScript(shot), isTrue);
    expect(looksLikeHaikuoScript('一位护士在深夜值班时遇到的故事，很好看。'), isFalse);
    expect(looksLikeHaikuoScript('主演：张三 / 李四　地区：日本'), isFalse);
  });

  test('标题里的指令也剥干净', () {
    expect(cleanHaikuoText(shot), '');
    expect(cleanHaikuoText('::简介 正常标题'), '正常标题');
  });
}
