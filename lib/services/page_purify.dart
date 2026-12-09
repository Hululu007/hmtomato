/// 页面净化启发式（12.79 批5）：壳原生实现，不注入脚本。
///
/// 作用对象是壳内已解析的 HTML（`package:html` 的 DOM），不是 WebView：
/// 净化只在 Dart 侧删节点，不向页面注入 JS、不改页面脚本行为。
/// 消费点是 [HtmlUtils.clean]（网页爬取管线），开关见
/// [PagePurifyPreferences]（默认开）。
library;

import 'package:flutter/foundation.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:shared_preferences/shared_preferences.dart';

/// 净化总开关存盘键（SharedPreferences，与其它外观偏好同口径）。
const String pagePurifyEnabledKey = 'page_purify_enabled_v1';

/// 净化配置：默认档只删高置信广告/干扰；激进档再加链接农场与小横幅。
@immutable
class PagePurifyConfig {
  const PagePurifyConfig({
    this.enabled = true,
    this.aggressive = false,
    this.extraBlockKeywords = const <String>{},
    this.extraAllowKeywords = const <String>{},
  });

  final bool enabled;
  final bool aggressive;
  final Set<String> extraBlockKeywords;
  final Set<String> extraAllowKeywords;

  static const PagePurifyConfig defaults = PagePurifyConfig();
  static const PagePurifyConfig aggressiveDefaults = PagePurifyConfig(
    aggressive: true,
  );
}

/// 单个元素的净化判定。
enum PurifyReason {
  /// 保留：正文/播放器/详情等内容节点。
  keep,

  /// id/class 命中广告关键词。
  adKeyword,

  /// iframe/img 的 src 命中广告投放域名。
  adNetwork,

  /// display:none / visibility:hidden / hidden 属性。
  hidden,

  /// fixed/absolute 悬浮层且几乎无正文。
  overlay,

  /// 激进档：通篇只剩链接、无正文。
  linkFarm,

  /// 激进档：带尺寸属性的小横幅图。
  tinyBanner,

  /// 无正文、无媒体子节点、无交互子节点的空壳。
  empty,
}

/// 判定结果：保留，或带原因移除。
@immutable
class PurifyDecision {
  const PurifyDecision.keep() : reason = PurifyReason.keep;
  const PurifyDecision.remove(this.reason);

  final PurifyReason reason;

  bool get keep => reason == PurifyReason.keep;
}

/// 净化一次的汇总：删了多少、按原因分、留了多少。
@immutable
class PagePurifyReport {
  const PagePurifyReport({
    required this.removed,
    required this.kept,
    required this.removedByReason,
  });

  final int removed;
  final int kept;
  final Map<PurifyReason, int> removedByReason;

  int removedFor(PurifyReason reason) => removedByReason[reason] ?? 0;
}

/// 页面净化：纯 Dart 启发式 + DOM 删节点。
class PagePurify {
  PagePurify._();

  /// id/class 里的广告关键词（英文小写 + 中文）。短词（<=3 字符）只按
  /// token 全等命中，避免 `ad` 误伤 `load`/`header` 这类词；
  /// 长词按子串命中。
  static const Set<String> blockKeywords = <String>{
    'ad',
    'ads',
    'advert',
    'advertisement',
    'banner',
    'sponsor',
    'sponsored',
    'popup',
    'pop-up',
    'modal',
    'overlay',
    'interstitial',
    'promo',
    'promotion',
    'taboola',
    'outbrain',
    'mgid',
    'adslot',
    'ad-container',
    'ad-wrapper',
    'ad-banner',
    'float-ad',
    'sticky-ad',
    'google-ad',
    'download-app',
    'app-download',
    'app-banner',
    'open-app',
    '广告',
    '推广',
    '弹窗',
    '悬浮',
    '浮层',
  };

  /// 命中即保留的正文/播放器类名（白名单优先于黑名单）。
  static const Set<String> allowKeywords = <String>{
    'article-body',
    'post-content',
    'detail-content',
    'video-player',
    'player-container',
    'episode-list',
    'chapter-content',
    'content-body',
  };

  /// 命中即保留的标签（白名单优先于黑名单）。
  static const Set<String> allowTags = <String>{
    'article',
    'main',
    'video',
    'audio',
  };

  /// 永不删除的骨架标签。
  static const Set<String> skeletonTags = <String>{'html', 'head', 'body'};

  /// 广告投放域名（iframe/img/script 的 src 子串命中）。
  static const Set<String> adNetworkHosts = <String>{
    'doubleclick.net',
    'googlesyndication.com',
    'googleadservices.com',
    'adservice.',
    'adsystem',
    'taboola.com',
    'outbrain.com',
    'mgid.com',
    'adnxs.com',
    'criteo.com',
    'amazon-adsystem',
  };

  /// 空壳判定里算「有内容」的子节点标签。
  static const Set<String> contentChildTags = <String>{
    'img',
    'video',
    'audio',
    'iframe',
    'input',
    'button',
    'select',
    'textarea',
    'canvas',
    'table',
  };

  /// 判定一个元素：保留或带原因移除。
  static PurifyDecision classifyElement(
    dom.Element element, {
    PagePurifyConfig config = PagePurifyConfig.defaults,
  }) {
    if (!config.enabled) return const PurifyDecision.keep();
    final tag = element.localName ?? '';
    if (skeletonTags.contains(tag)) return const PurifyDecision.keep();
    if (allowTags.contains(tag)) return const PurifyDecision.keep();

    final id = (element.id).toLowerCase();
    final className = (element.attributes['class'] ?? '').toLowerCase();
    final style = (element.attributes['style'] ?? '').toLowerCase();
    final haystack = '$id $className';

    // 白名单类名优先：正文容器即使带了可疑词也不删。
    for (final keyword in <String>{
      ...allowKeywords,
      ...config.extraAllowKeywords,
    }) {
      if (_matchesKeyword(haystack, keyword)) {
        return const PurifyDecision.keep();
      }
    }

    // 隐藏节点：display:none / visibility:hidden / hidden 属性。
    if (element.attributes.containsKey('hidden') ||
        style.contains('display:none') ||
        style.contains('display: none') ||
        style.contains('visibility:hidden') ||
        style.contains('visibility: hidden')) {
      return const PurifyDecision.remove(PurifyReason.hidden);
    }

    // 广告关键词：id/class 命中。
    for (final keyword in <String>{
      ...blockKeywords,
      ...config.extraBlockKeywords,
    }) {
      if (_matchesKeyword(haystack, keyword)) {
        return const PurifyDecision.remove(PurifyReason.adKeyword);
      }
    }

    // 广告投放域名：iframe/img 的 src 命中。
    if (element.localName == 'iframe' || element.localName == 'img') {
      final src = (element.attributes['src'] ?? '').toLowerCase();
      for (final host in adNetworkHosts) {
        if (src.contains(host)) {
          return const PurifyDecision.remove(PurifyReason.adNetwork);
        }
      }
    }

    final text = element.text.trim();
    final textLength = text.length;

    // 悬浮层：fixed/absolute 且几乎无正文（<40 字）。
    if ((style.contains('position:fixed') ||
            style.contains('position: fixed') ||
            style.contains('position:absolute') ||
            style.contains('position: absolute')) &&
        textLength < 40) {
      return const PurifyDecision.remove(PurifyReason.overlay);
    }

    if (config.aggressive) {
      // 链接农场：通篇只剩链接、无正文。
      if (textLength > 0 && textLength <= 200) {
        final linkTextLength = element
            .querySelectorAll('a')
            .map((a) => a.text.trim().length)
            .fold<int>(0, (sum, n) => sum + n);
        if (linkTextLength >= textLength * 4 ~/ 5) {
          return const PurifyDecision.remove(PurifyReason.linkFarm);
        }
      }
      // 小横幅图：带尺寸属性、宽 >=300 且高 <=100 的图片。
      if (element.localName == 'img') {
        final width = int.tryParse(element.attributes['width'] ?? '');
        final height = int.tryParse(element.attributes['height'] ?? '');
        if (width != null &&
            height != null &&
            width >= 300 &&
            height <= 100) {
          return const PurifyDecision.remove(PurifyReason.tinyBanner);
        }
      }
    }

    // 空壳：无正文、无媒体/交互子节点。媒体/交互节点本身就是内容，
    // 不按空壳删（img/video/iframe 自身无正文也不能删）。
    if (textLength == 0 && !contentChildTags.contains(tag)) {
      final hasContentChild = element.querySelectorAll('*').any(
        (child) => contentChildTags.contains(child.localName ?? ''),
      );
      if (!hasContentChild) {
        return const PurifyDecision.remove(PurifyReason.empty);
      }
    }

    return const PurifyDecision.keep();
  }

  /// 对已解析文档做净化：自底向上删节点（先删最深的，父节点移除不
  /// 重复计数），返回汇总。开关关时不删任何节点。
  static PagePurifyReport purifyDocument(
    dom.Document doc, {
    PagePurifyConfig config = PagePurifyConfig.defaults,
  }) {
    final removedByReason = <PurifyReason, int>{};
    var kept = 0;
    if (!config.enabled) {
      kept = doc.querySelectorAll('*').length;
      return PagePurifyReport(
        removed: 0,
        kept: kept,
        removedByReason: removedByReason,
      );
    }
    // 按深度倒序：子节点先判定，父节点后判定。
    final elements = doc.querySelectorAll('*').toList();
    elements.sort(
      (a, b) => _depth(b).compareTo(_depth(a)),
    );
    var removed = 0;
    for (final element in elements) {
      // 父节点已删时子节点已不在树上，跳过。
      if (element.parent == null) continue;
      final decision = classifyElement(element, config: config);
      if (decision.keep) {
        kept++;
      } else {
        element.remove();
        removed++;
        removedByReason[decision.reason] =
            (removedByReason[decision.reason] ?? 0) + 1;
      }
    }
    return PagePurifyReport(
      removed: removed,
      kept: kept,
      removedByReason: removedByReason,
    );
  }

  /// 解析 HTML、净化、返回 body 内层 HTML（爬取管线直接用）。
  static String purifyHtml(
    String html, {
    PagePurifyConfig config = PagePurifyConfig.defaults,
  }) {
    final doc = html_parser.parse(html);
    purifyDocument(doc, config: config);
    final body = doc.body;
    return body?.innerHtml ?? doc.documentElement?.innerHtml ?? '';
  }

  static int _depth(dom.Node node) {
    var depth = 0;
    var current = node.parent;
    while (current != null) {
      depth++;
      current = current.parent;
    }
    return depth;
  }

  static bool _matchesKeyword(String haystack, String keyword) {
    final word = keyword.toLowerCase();
    if (word.length <= 3) {
      // 短词按 token 全等：`ad` 不命中 `load`/`header`。
      final tokens = haystack
          .split(RegExp(r'[^a-z0-9\u4e00-\u9fa5]+'))
          .where((t) => t.isNotEmpty);
      return tokens.any((t) => t == word);
    }
    return haystack.contains(word);
  }
}

/// 页面净化总开关：内存态 + SharedPreferences 持久化（默认开）。
///
/// 与 [PlayerPreferences] 同口径：读不到退化为默认，不阻塞启动；
/// 写盘失败只丢持久化，内存态照常生效。
class PagePurifyPreferences {
  PagePurifyPreferences._();

  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(true);
  static bool _loaded = false;

  /// 启动时读盘（已读过不再重复读）；[stored] 由调用方在启动偏好
  /// 汇总处传入，避免多一次 SharedPreferences 实例化。
  static void applyStored(bool? stored) {
    if (_loaded) return;
    _loaded = true;
    enabled.value = stored ?? true;
  }

  static Future<void> load() async {
    if (_loaded) return;
    try {
      final sp = await SharedPreferences.getInstance();
      applyStored(sp.getBool(pagePurifyEnabledKey));
    } catch (_) {
      applyStored(null);
    }
  }

  static Future<void> setEnabled(bool value) async {
    enabled.value = value;
    _loaded = true;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(pagePurifyEnabledKey, value);
    } catch (_) {
      // 忽略持久化失败：内存态照常生效。
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _loaded = false;
    enabled.value = true;
  }
}
