import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:fqapp/widgets/xp/xp_dialog.dart';

import '../widgets/series_detail/moyi_detail_theme.dart';
import '../widgets/site_grid_dialog.dart';
import 'haikuo_clipboard.dart';
import 'haikuo_codec.dart';
import 'haikuo_program.dart';
import 'haikuo_runner_page.dart';
import 'haikuo_site_client.dart';
import 'haikuo_store.dart';

/// 番茄侧海阔站接线（2026-12-05 海阔移植一期）：
///
/// 海阔不建独立区域——规则仓库就是核心里的一个站源仓库，海阔站
/// 以普通条目形态进影视区站点列表的「插件区」，与 idj 插件站
/// 共用一个区（条目 id 带 `hiker:` 前缀作类型标记，点击走运行页、
/// 长按走卸载/分享，与插件站各走各路、互不干扰）。
///
/// 本文件集中放：共用仓库实例、条目映射、打开运行页、长按卸载、
/// 长按分享（编口令）、剪切板口令检测弹窗。

/// 全 App 共用一份海阔规则仓库（文件落盘存储，多实例同文件，
/// 用一份只是省去重复装载）。
final HaikuoStore haikuoStore = HaikuoStore();

/// 海阔站在站点列表里的 id 前缀（类型标记）。
const String hikerSiteIdPrefix = 'hiker:';

/// 海阔站名同步缓存：选站弹窗/条目组表时顺手填，供当前站名
/// 这类同步取值点（首页影视站名、影视页站名片）读——仓库是
/// 异步的，同步点读不到时回落空，不编名。
final Map<String, String> _hikerSiteNameCache = {};

String? hikerSiteNameSync(String? siteId) =>
    siteId == null ? null : _hikerSiteNameCache[siteId];

String hikerSiteIdOf(HaikuoProgram program) =>
    '$hikerSiteIdPrefix${program.id}';

bool isHikerSiteId(String? id) =>
    id != null && id.startsWith(hikerSiteIdPrefix);

String hikerProgramIdOf(String siteId) =>
    siteId.substring(hikerSiteIdPrefix.length);

/// 海阔站 → 插件区条目（组沿影视区插件站老口径进「视频」组）。
Future<List<SiteGridEntry>> hikerPluginZoneEntries({
  HaikuoStore? store,
}) async {
  final programs = await (store ?? haikuoStore).list();
  for (final program in programs) {
    _hikerSiteNameCache[hikerSiteIdOf(program)] = program.name;
  }
  return [
    for (final program in programs)
      (
        id: hikerSiteIdOf(program),
        name: program.name,
        zone: SiteGridZone.plugin,
        group: SiteGridGroup.video,
      ),
  ];
}

Future<HaikuoProgram?> hikerProgramForSiteId(
  String siteId, {
  HaikuoStore? store,
}) async {
  if (!isHikerSiteId(siteId)) return null;
  final targetId = hikerProgramIdOf(siteId);
  final programs = await (store ?? haikuoStore).list();
  for (final program in programs) {
    if (program.id == targetId) return program;
  }
  return null;
}

/// 长按卸载：真删仓库里该条规则（programs.json 落盘删除，重启
/// 不复活）。删完回 true；条目本就不存在回 false。
Future<bool> uninstallHikerSite(String siteId, {HaikuoStore? store}) async {
  final s = store ?? haikuoStore;
  final program = await hikerProgramForSiteId(siteId, store: s);
  if (program == null) return false;
  await s.remove(program.id);
  return true;
}

/// 长按分享：把该条规则编成海阔官方口令（导入链认的同一种
/// ￥ 口令）。条目不存在回 null。
Future<String?> hikerShareCodeForSite(
  String siteId, {
  HaikuoStore? store,
}) async {
  final program = await hikerProgramForSiteId(siteId, store: store);
  if (program == null) return null;
  return HaikuoCodec.buildShareCode(program);
}

/// 点开海阔站：直达该站运行页（规则作者排版的 WebView 页，
/// 播放时转交影视区播放器，见 haikuo_play_bridge）。
/// 二期起只作兜底：能壳内一体化的规则站点走当前站路（见
/// [haikuoShellBlockReasonForSiteId]），映射不了的才来这里。
/// HGhubX 格式已按「先收进来」进了库，但两套引擎都还跑不了它：
/// 不推运行页（推了只会白屏报错），直接中文说明（降级不判死，
/// 条目保留在插件区，见报告 §12）。
Future<void> openHikerSite(
  BuildContext context,
  String siteId, {
  HaikuoStore? store,
}) async {
  final program = await hikerProgramForSiteId(siteId, store: store);
  if (program == null || !context.mounted) return;
  if (program.ruleType == 'hghubX') {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('这是 HGhubX 格式的规则，壳内暂不支持运行，先给你收在插件区里'),
      ),
    );
    return;
  }
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => HaikuoRunnerPage(program: program),
    ),
  );
}

// ---------------------------------------------------------------------------
// 二期：壳内一体化接线（规则站点 = 普通站点）
// ---------------------------------------------------------------------------

/// 该海阔站能不能壳内一体化：回 null 表示能（选站后落当前站、
/// 走壳的分类/网格/详情/播放）；回中文原因表示只能回落运行页。
/// 判定与 [haikuoClientForSiteId] 共用同一份能力探针，两处
/// 结论不许不一致。
Future<String?> haikuoShellBlockReasonForSiteId(
  String siteId, {
  HaikuoStore? store,
}) async {
  final program = await hikerProgramForSiteId(siteId, store: store);
  if (program == null) return '规则不存在';
  return haikuoShellBlockReason(program);
}

/// 按站点 id 建壳站点客户端（登记表 `hiker:` 分支与测试共用）：
/// 规则不存在或能力探针不过 → null（调用方回落运行页/报不可用）。
Future<HaikuoSiteContentClient?> haikuoClientForSiteId(
  String siteId, {
  HaikuoStore? store,
  HaikuoEvalFn? evalFn,
}) async {
  if (!isHikerSiteId(siteId)) return null;
  return haikuoClientForProgramId(
    hikerProgramIdOf(siteId),
    store: store ?? haikuoStore,
    evalFn: evalFn,
  );
}

/// 全部可壳内一体化的海阔站 id：当前站回落校正的合法集要用
/// （海阔站不在登记表里，不补这份名单，已保存的海阔当前站
/// 会在冷启/回落校正时被误判为野 id 换掉）。
Future<List<String>> hikerShellSiteIds({HaikuoStore? store}) async {
  final programs = await (store ?? haikuoStore).list();
  return [
    for (final program in programs)
      if (haikuoShellBlockReason(program) == null) hikerSiteIdOf(program),
  ];
}

/// 保存过的站点 id 是不是可壳内一体化的海阔站（冷启恢复当前
/// 站时用）。
Future<bool> isHikerShellSiteId(String? siteId, {HaikuoStore? store}) async {
  if (!isHikerSiteId(siteId)) return false;
  return await haikuoShellBlockReasonForSiteId(siteId!, store: store) == null;
}

/// 剪贴板检测正在跑（含弹窗已打开）：全局监听与页面触发点
/// 共用这把锁，同一时刻只许一处在查/在弹，不叠窗。
bool _haikuoClipboardPromptBusy = false;

/// 剪贴板口令检测入口（护栏一：同一内容只弹一次，靠摘要存取；
/// 护栏二：App 自己复制的口令不回弹，复制点先调
/// [markHaikuoSelfCopiedText] 落摘要；护栏三：候选解出的规则
/// 全部已在仓库里时不弹）。
///
/// 触发点（二期放宽为全局）：App 前台监听
/// [HaikuoClipboardMonitor]（回前台＋冷启首帧，任意页面都弹）
/// 为主，影视区站点列表打开时与影视页回前台的旧触发点保留，
/// 三路共用摘要去重与在飞锁，不会重复弹。安卓只允许前台读
/// 剪贴板，本函数也只在前台被调用。
///
/// 返回 true 表示本次有新站导入成功。
Future<bool> maybePromptHaikuoClipboardImport(
  BuildContext context, {
  HaikuoStore? store,
  HaikuoClipboardSeenStore? seenStore,
}) async {
  if (_haikuoClipboardPromptBusy) return false;
  _haikuoClipboardPromptBusy = true;
  try {
    return await _maybePromptHaikuoClipboardImportInner(
      context,
      store: store,
      seenStore: seenStore,
    );
  } finally {
    _haikuoClipboardPromptBusy = false;
  }
}

/// 全局剪贴板监听（二期）：App 回到前台（以及冷启首帧）就查
/// 一次剪贴板，不绑任何页面——用户停在哪个界面，检测到新口令
/// 都经导航键的上下文弹窗。页面级旧触发点保留作冗余，三路
/// 共用 [maybePromptHaikuoClipboardImport] 的在飞锁与摘要
/// 去重，不叠弹、不重弹。
class HaikuoClipboardMonitor with WidgetsBindingObserver {
  HaikuoClipboardMonitor._();

  static final HaikuoClipboardMonitor instance = HaikuoClipboardMonitor._();

  BuildContext? Function()? _contextProvider;
  HaikuoStore? _storeOverride;
  HaikuoClipboardSeenStore? _seenStoreOverride;
  bool _installed = false;
  bool _checking = false;
  DateTime? _lastCheckAt;

  /// 挂监听：[contextProvider] 给弹窗用的上下文（主 App 传
  /// 导航键的 currentContext）。重复调只更新提供者，不重复挂。
  /// store / seenStore 仅测试注入用，生产走默认全局件。
  void install({
    required BuildContext? Function() contextProvider,
    HaikuoStore? store,
    HaikuoClipboardSeenStore? seenStore,
  }) {
    _contextProvider = contextProvider;
    _storeOverride = store;
    _seenStoreOverride = seenStore;
    if (_installed) return;
    _installed = true;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    if (_checking) return;
    final now = DateTime.now();
    final last = _lastCheckAt;
    if (last != null && now.difference(last) < const Duration(seconds: 2)) {
      return;
    }
    _lastCheckAt = now;
    _checking = true;
    try {
      final context = _contextProvider?.call();
      if (context == null || !context.mounted) return;
      await maybePromptHaikuoClipboardImport(
        context,
        store: _storeOverride,
        seenStore: _seenStoreOverride,
      );
    } catch (_) {
      // 全局监听的查错不许冒泡打断前台页面：摘要去重保证下次
      // 回前台还会再查。
    } finally {
      _checking = false;
    }
  }
}

Future<bool> _maybePromptHaikuoClipboardImportInner(
  BuildContext context, {
  HaikuoStore? store,
  HaikuoClipboardSeenStore? seenStore,
}) async {
  final seen = seenStore ?? SharedPrefsHaikuoClipboardSeenStore();
  String? text;
  try {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    text = data?.text;
  } catch (_) {
    return false;
  }
  if (text == null || text.trim().isEmpty) return false;
  final candidates = HaikuoClipboardScan.extract(text);
  final digest = HaikuoClipboardScan.digestOf(text);
  if (await seen.readDigest() == digest) return false;
  // 先落摘要：无论导入与否、含取消，本内容都不再重复弹。
  await seen.writeDigest(digest);
  if (candidates.isEmpty) return false;
  // 护栏三：候选能离线解出的规则全部已在仓库里（同一批规则换
  // 了文本形态再来）→ 不弹。解不出（云口令/链接等要联网的）
  // 按未导入处理，照常弹。判断只用仓库的同步快照
  // （HaikuoStore.lastKnownPrograms）：冷会话还没读过库时快照
  // 为空，跳过本护栏照常弹——不为它现读盘阻塞弹窗（真 IO 在
  // 假时钟测试区里等不到、生产里也没必要让用户等读盘）；真
  // 导入时有同名替换兜底，不会堆出重复条目。
  final guardStore = store ?? haikuoStore;
  final knownPrograms = guardStore.lastKnownPrograms;
  if (knownPrograms != null) {
    var allImported = true;
    for (final candidate in candidates) {
      if (!await haikuoCandidateAlreadyImported(
        candidate.text,
        () async => knownPrograms,
      )) {
        allImported = false;
        break;
      }
    }
    if (allImported) return false;
  }
  if (!context.mounted) return false;

  List<HaikuoClipboardCandidate> chosen;
  if (candidates.length == 1) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => XpAlertDialog(
        key: const ValueKey('hiker-clipboard-confirm'),
        backgroundColor: moyiSheetFill,
        title: const Text(
          '温馨提示',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
        ),
        content: Text(
          '剪贴板检测到小程序规则「${candidates.first.label}」，是否立即导入？',
          style: const TextStyle(fontSize: 14, color: moyiBodyOnDark),
        ),
        actions: [
          TextButton(
            key: const ValueKey('hiker-clipboard-confirm-cancel'),
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey('hiker-clipboard-confirm-ok'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('立即导入', style: TextStyle(color: moyiGold)),
          ),
        ],
      ),
    );
    if (confirmed != true) return false;
    chosen = candidates;
  } else {
    final picked = await showDialog<List<HaikuoClipboardCandidate>>(
      context: context,
      builder: (dialogContext) => XpAlertDialog(
        key: const ValueKey('hiker-clipboard-list'),
        backgroundColor: moyiSheetFill,
        title: const Text(
          '检测到多条小程序规则',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
        ),
        // 批量不设上限：条目再多也全列，列表自己滚动，
        // 不靠砍条数解决呈现。
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final candidate in candidates)
                  ListTile(
                    key: ValueKey(
                      'hiker-clipboard-item-${candidate.text.hashCode}',
                    ),
                    title: Text(
                      candidate.label,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                    ),
                    trailing: const Icon(
                      Icons.download,
                      color: moyiCyan,
                      size: 18,
                    ),
                    onTap: () => Navigator.pop(dialogContext, [candidate]),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('hiker-clipboard-list-cancel'),
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey('hiker-clipboard-list-all'),
            onPressed: () => Navigator.pop(dialogContext, candidates),
            child: const Text('全部导入', style: TextStyle(color: moyiGold)),
          ),
        ],
      ),
    );
    if (picked == null || picked.isEmpty) return false;
    chosen = picked;
  }
  if (!context.mounted) return false;

  final s = store ?? haikuoStore;
  final report = await importHaikuoCandidates(s, chosen, origin: '剪贴板');
  final imported = report.importedPrograms.length;
  if (!context.mounted) return imported > 0;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (chosen.length == 1) {
    // 单条老路：成功短提示（替换提示按同名口径带上）、失败直报原因。
    if (report.failures.isNotEmpty) {
      messenger?.showSnackBar(
        SnackBar(content: Text(report.failures.first.failure!)),
      );
    } else if (imported > 0) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            '已导入 $imported 个海阔站，在站点列表「插件区」里'
            '${report.replacedNames.isEmpty ? '' : '；已替换同名规则 ${report.replacedNames.join('、')}'}',
          ),
        ),
      );
    }
  } else {
    // 多条：中文汇总（成功逐条列名、失败列名＋原因）。
    messenger?.showSnackBar(
      SnackBar(
        content: Text(report.summaryText),
        duration: const Duration(seconds: 6),
      ),
    );
  }
  return imported > 0;
}
