import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../hiker/haikuo_helpers.dart';
import '../hiker/haikuo_store.dart';
import '../hiker/haikuo_zip_import.dart';
import '../hiker/hiker_sites.dart';
import 'file_text_picker.dart';
import 'source_registry.dart';

/// 本地文件批量导入：统一入口的服务层（站源管理页“批量导入本地文件”
/// 按钮背后）。一次多选 py/json/html/js，逐个按扩展名 + 内容嗅探
/// 分流到注册表现成的解析器，单个失败不中断整批，最后汇总一次。
///
/// 分区文案与影视区切换弹窗的口径一致（video_page.dart 的
/// videoPagePlayableSites：video/mixed 的 py/jar/js/xbpq/自定义站
/// 与有探索地址的书源进影视区；小说/漫画/听书进阅读区）。这里按
/// 同一组判定复述，不直接引页面文件，避免服务层反向依赖页面；
/// 单测里用 videoPagePlayableSites 对同一批条目做一致性校验，
/// 判定漂移会被测试抓住。
String zoneLabelForEntry(SourceEntry entry) {
  final videoKind =
      entry.kind == SourceKind.customMaccms ||
      entry.kind == SourceKind.pyImport ||
      entry.kind == SourceKind.jarImport ||
      entry.kind == SourceKind.jsImport ||
      entry.kind == SourceKind.xbpqImport ||
      (entry.kind == SourceKind.legadoImport &&
          entry.extra['hasExplore'] == true);
  if (videoKind &&
      entry.enabled &&
      (entry.contentType == ContentType.video ||
          entry.contentType == ContentType.mixed)) {
    return '影视区';
  }
  if (isBookSourceEntry(entry)) return '${entry.contentType.label}区';
  // 本地网页、TVBox 配置父条目等：不进任何区，只在站源管理里可见。
  return '站源管理可见';
}

/// 刚导进视频站后，影视区切换弹窗下一次打开时一次性切到导入区，
/// 让用户直接看到新站（读一次即清掉，不影响以后的默认区）。
/// 标记写在 SharedPreferences 里：站源管理页与影视页不在同一栈，
/// 靠内存变量传不过去。
const _openImportZoneOnceKey = 'juhe_site_grid_open_import_zone_once';

Future<void> markSiteGridOpenImportZoneOnce() async {
  try {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_openImportZoneOnceKey, true);
  } catch (_) {}
}

Future<bool> consumeSiteGridOpenImportZoneOnce() async {
  try {
    final preferences = await SharedPreferences.getInstance();
    final value = preferences.getBool(_openImportZoneOnceKey) ?? false;
    if (value) await preferences.remove(_openImportZoneOnceKey);
    return value;
  } catch (_) {
    return false;
  }
}

/// 单个导入结果的文案：一个站写“站名（分区）”，多个站逗号连起来，
/// 超过 5 个只列前 5 个、后面写“等共 N 个站”。
String describeImportedEntries(List<SourceEntry> entries) {
  if (entries.isEmpty) return '已导入';
  const shownMax = 5;
  final shown = entries.take(shownMax).map(
    (e) => '${e.name}（${zoneLabelForEntry(e)}）',
  );
  final tail = entries.length > shownMax
      ? '等共 ${entries.length} 个站'
      : '';
  return '已导入 ${entries.length} 个站：${[...shown, if (tail.isNotEmpty) tail].join('、')}';
}

/// JSON 内容嗅探出的种类：三种 JSON 长得不一样，不能只按扩展名分流。
enum LocalJsonKind { legado, tvbox, xbpq, hiker }

/// 海阔小程序规则的特征字段（2026-12-06 加）：这批规则是海阔视界
/// 导出的原生格式，靠 find_rule/col_type/class_name/detail_find_rule
/// 这类字段与 TVBox、XBPQ 区分；url 写成 hiker:// 也算铁证。
/// 只认特征、不认单个键：XBPQ 规则里也偶尔出现 class_name，
/// 单看它会把海阔规则错判进 XBPQ 链（跑出来是空站）。
bool _looksLikeHikerRule(Map map) {
  // HGhubX 形态（{manifest, code}）：判定口径与 HaikuoCodec 逐字一致
  // （haikuo_codec.dart:373-381）：manifest 是对象、code 是长度 ≥6
  // 的字符串即认；code 小于 6 不是规则。
  final manifest = map['manifest'];
  final code = map['code'];
  if (manifest is Map && code is String && code.trim().length >= 6) {
    return true;
  }
  final url = '${map['url'] ?? ''}'.trim().toLowerCase();
  if (url.startsWith('hiker://')) return true;
  for (final key in const [
    'find_rule',
    'findRule',
    'detail_find_rule',
    'sdetail_find_rule',
    'searchFind',
    'searchfind',
    'col_type',
    'last_chapter_rule',
    'preRule',
    'pre_rule',
  ]) {
    if (map.containsKey(key)) return true;
  }
  // 有名称且分类声明成海阔口径（class_name + class_url 成对）也算。
  final hasName = map.containsKey('title') || map.containsKey('name');
  return hasName &&
      map.containsKey('class_name') &&
      map.containsKey('class_url');
}

/// 按内容嗅探 JSON 种类：Legado 书源认 bookSourceUrl/bookSourceName；
/// TVBox 配置认 sites 数组（或直接是带 api/key 的站点数组）；
/// 海阔小程序规则认 find_rule/col_type/hiker:// 等特征；
/// XBPQ 规则认 base/cateUrl/主页url/分类url/数组等规则字段。
/// 认不出返回 null，调用方按“无法识别”报错，不硬猜。
LocalJsonKind? sniffJsonKind(dynamic decoded) {
  bool hasAnyKey(Map map, List<String> keys) {
    for (final key in keys) {
      if (map.containsKey(key)) return true;
    }
    return false;
  }

  if (decoded is Map) {
    if (hasAnyKey(decoded, ['bookSourceUrl', 'bookSourceName'])) {
      return LocalJsonKind.legado;
    }
    // 包一层的 `{code:200, data:[...]}`：种类由 data 里决定。
    final wrapped = decoded['data'];
    if (wrapped is Map || wrapped is List) {
      final inner = sniffJsonKind(wrapped);
      if (inner != null) return inner;
    }
    if (decoded['sites'] is List) return LocalJsonKind.tvbox;
    if (_looksLikeHikerRule(decoded)) return LocalJsonKind.hiker;
    if (hasAnyKey(decoded, [
      'base',
      'host',
      'homeUrl',
      '主页url',
      'cateUrl',
      '分类url',
      'classUrl',
      '数组',
      'listNode',
      'cateNode',
      '搜索url',
      'searchUrl',
      '线路数组',
      'lineNode',
    ])) {
      return LocalJsonKind.xbpq;
    }
    return null;
  }
  if (decoded is List) {
    var sawLegado = false;
    var sawTvbox = false;
    var sawHiker = 0;
    var maps = 0;
    for (final item in decoded) {
      if (item is! Map) continue;
      maps++;
      if (hasAnyKey(item, ['bookSourceUrl', 'bookSourceName'])) {
        sawLegado = true;
      }
      if (hasAnyKey(item, ['api', 'key'])) sawTvbox = true;
      if (_looksLikeHikerRule(item)) sawHiker++;
    }
    if (sawLegado) return LocalJsonKind.legado;
    // 数组里过半是海阔规则就当海阔规则包（单条 TVBox 站点对象
    // 不会被误认：它没有 find_rule/col_type，也没有 class_name 对）。
    if (sawHiker > 0 && sawHiker * 2 >= maps) {
      return LocalJsonKind.hiker;
    }
    if (sawTvbox) return LocalJsonKind.tvbox;
    return null;
  }
  return null;
}

/// 本地文件分流到的解析器。
enum LocalImportKind {
  py,
  js,
  jsonLegado,
  jsonTvbox,
  jsonXbpq,

  /// 海阔小程序规则（JSON 形态；口令走海阔自己那条导入链）。
  jsonHiker,
  html,
}

/// 扩展名 + 内容嗅探分流：.py 走 py 蜘蛛；.js 走 js 蜘蛛；.json 按
/// 内容嗅探三种 JSON；.html/.htm 走本地网页；扩展名不在表里或没有
/// 扩展名时按内容嗅探（{ 或 [ 开头走 JSON，含 class Spider 走 py，
/// 含 <html 走 html）。都认不出抛 StateError，写清文件名与原因，
/// 不硬猜、不静默跳过。
LocalImportKind classifyLocalImportFile(String name, String text) {
  final lowerName = name.toLowerCase();
  final ext = lowerName.contains('.')
      ? lowerName.split('.').last
      : '';
  final trimmed = text.trimLeft();
  if (ext == 'py') return LocalImportKind.py;
  if (ext == 'js') return LocalImportKind.js;
  if (ext == 'html' || ext == 'htm') return LocalImportKind.html;
  if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException {
      throw StateError('$name：不是有效的 JSON');
    }
    return switch (sniffJsonKind(decoded)) {
      LocalJsonKind.legado => LocalImportKind.jsonLegado,
      LocalJsonKind.tvbox => LocalImportKind.jsonTvbox,
      LocalJsonKind.xbpq => LocalImportKind.jsonXbpq,
      LocalJsonKind.hiker => LocalImportKind.jsonHiker,
      null => throw StateError(
        '$name：JSON 内容无法识别（不是书源、TVBox 配置、XBPQ 规则或海阔规则）',
      ),
    };
  }
  if (text.contains('class Spider') || text.contains('def homeContent')) {
    return LocalImportKind.py;
  }
  if (text.contains('function homeContent')) return LocalImportKind.js;
  if (trimmed.toLowerCase().contains('<html')) {
    return LocalImportKind.html;
  }
  throw StateError('$name：无法识别的文件类型（只认 .py / .js / .json / .html，内容也对不上）');
}

/// 单个文件的导入结果：成功时列出导进来的站（站名 + 分区），
/// 失败时 error 写清原因。
class LocalImportFileResult {
  const LocalImportFileResult({
    required this.fileName,
    required this.ok,
    this.sites = const [],
    this.siteIds = const [],
    this.error = '',
  });

  final String fileName;
  final bool ok;

  /// 成功时导进来的站：站名 + 分区。
  final List<({String name, String zone})> sites;

  /// 成功时导进来的站 id（与 [sites] 同序）：切站弹窗导入流
  /// 靠它重开弹窗时落区定位（site_import_flow.dart）。
  final List<String> siteIds;
  final String error;
}

/// 一批的导入结果：成功几个、失败几个、失败的是哪几个文件与原因、
/// 每个站分到哪个区；成功与失败都写清，不留“没反应”。
class LocalImportBatchResult {
  const LocalImportBatchResult({required this.results});

  final List<LocalImportFileResult> results;

  int get successCount => results.where((r) => r.ok).length;

  int get failureCount => results.where((r) => !r.ok).length;

  bool get hasVideoZoneSite =>
      results.any((r) => r.sites.any((s) => s.zone == '影视区'));

  /// 本批全部新站 id（按文件与登记顺序），供调用方重开切站弹窗
  /// 时落区定位。
  List<String> get importedSiteIds => [
    for (final result in results) ...result.siteIds,
  ];

  /// 汇总行：首行成功/失败数，后面每文件一行。
  List<String> get summaryLines {
    final lines = <String>[
      failureCount == 0
          ? '全部导入成功，共 $successCount 个文件'
          : '成功 $successCount 个，失败 $failureCount 个',
    ];
    for (final result in results) {
      if (result.ok) {
        final sites = result.sites
            .map((s) => '${s.name}（${s.zone}）')
            .join('、');
        lines.add('成功：${result.fileName} → $sites');
      } else {
        lines.add('失败：${result.fileName}（${result.error}）');
      }
    }
    return lines;
  }

  String get summaryText => summaryLines.join('\n');
}

/// 本地文件批量导入服务：单例，背后是 SourceRegistry.instance。
class LocalFileImportService {
  LocalFileImportService._();

  static final LocalFileImportService instance = LocalFileImportService._();

  /// 海阔规则导入的落点仓库：默认用全 App 共用的 [haikuoStore]
  /// （与口令导入同一仓库同一登记口径）；仅测试注入临时仓库用。
  HaikuoStore? hikerStoreOverride;

  /// 批量导入已选到的文件：每个文件各自 try/catch，单个失败不中断
  /// 整批、继续导后面的；最后返回汇总结果（调用方弹一次）。
  /// 读不到字节的文件（error 已记）也照常进汇总，不掀整批。
  /// 这一批里有视频区新站时，写一次“下次打开切换弹窗切导入区”
  /// 标记，让用户导完直接看到新站。
  /// [onProgress] 在每个文件开导前回调一次（下标从 0 起），供
  /// 调用方显示「第 i/N 个：文件名」进度（切站弹窗导入流用；
  /// 站源管理页旧调用不传、行为不变）。
  Future<LocalImportBatchResult> importPickedFiles(
    List<PickedTextFile> files, {
    void Function(int index, int total, String fileName)? onProgress,
  }) async {
    final results = <LocalImportFileResult>[];
    for (var i = 0; i < files.length; i++) {
      final file = files[i];
      onProgress?.call(i, files.length, file.name);
      try {
        if (file.bytes == null) {
          throw StateError(file.error ?? '读取文件失败');
        }
        final bytes = file.bytes!;
        // 压缩包先行：zip 不能走文本判型，海阔备份包（规则库
        // ＋散件）由 zip 接缝按路径流式处理——字节先落临时文件，
        // 解压/校验/登记都在接缝里，整包不整份解压进内存。
        // 接缝返回 null（不是 zip）时照旧往下走。
        if (isZipBytes(bytes)) {
          final imported = await _importHikerZip(file.name, bytes);
          if (imported != null) {
            results.add(
              LocalImportFileResult(
                fileName: file.name,
                ok: true,
                sites: imported.sites,
                siteIds: imported.siteIds,
              ),
            );
            continue;
          }
        }
        // 二进制先行：SQLite 数据库不能走文本判型（解成文本
        // 必成乱码）。文件头是 SQLite 的一律按海阔原版规则库
        // 整库直迁（仓库自己认 articlelistrule 表、没有表会
        // 报中文实因）；名字叫 .db 却没有 SQLite 文件头的，
        // 直接报实因，不让它落进文本链报一句看不懂的无法识别。
        if (isSqliteBytes(bytes)) {
          final imported = await _importHikerDb(file.name, bytes);
          results.add(
            LocalImportFileResult(
              fileName: file.name,
              ok: true,
              sites: imported.sites,
              siteIds: imported.siteIds,
            ),
          );
          continue;
        }
        if (_hasDbExtension(file.name)) {
          throw StateError(
            '${file.name}：不是有效的数据库文件（文件头不是 SQLite 格式，可能已损坏或改错了扩展名）',
          );
        }
        final text = decodePickedText(bytes);
        final kind = classifyLocalImportFile(file.name, text);
        final base = _fileBase(file.name);
        if (kind == LocalImportKind.jsonHiker) {
          // 海阔规则不进登记表：落海阔仓库（与口令/文件导入同一
          // 落点），汇总按仓库回的条目写（站名＋影视区，id 带
          // hiker: 前缀供切站弹窗落扩展区定位）。
          final imported = await _importHikerJson(file.name, text);
          results.add(
            LocalImportFileResult(
              fileName: file.name,
              ok: true,
              sites: imported.sites,
              siteIds: imported.siteIds,
            ),
          );
          continue;
        }
        final entries = await _importOne(kind, base, file.name, text);
        results.add(
          LocalImportFileResult(
            fileName: file.name,
            ok: true,
            sites: [
              for (final entry in entries)
                (name: entry.name, zone: zoneLabelForEntry(entry)),
            ],
            siteIds: [for (final entry in entries) entry.id],
          ),
        );
      } catch (e) {
        results.add(
          LocalImportFileResult(
            fileName: file.name,
            ok: false,
            error: e.toString(),
          ),
        );
      }
    }
    final batch = LocalImportBatchResult(results: results);
    if (batch.hasVideoZoneSite) {
      await markSiteGridOpenImportZoneOnce();
    }
    return batch;
  }

  /// 海阔规则 JSON 落海阔仓库：与切站弹窗「导入海阔规则」的文件
  /// 路同一条链（HaikuoStore.importBytes，同名替换口径一致），
  /// 导成的站进影视区站列的扩展区。仓库认不出内容时它自己抛
  /// 中文 HaikuoFormatException，调用方按失败汇总。
  /// 返回汇总用的（站名＋分区）与站 id（hiker: 前缀）。
  Future<
    ({List<({String name, String zone})> sites, List<String> siteIds})
  >
  _importHikerJson(String fileName, String text) {
    return _importHikerBytes(
      fileName,
      utf8.encode(text),
      origin: '文件：$fileName',
      emptyMessage: '$fileName：海阔规则里没有可导入的小程序',
    );
  }

  /// 海阔原版规则库（.db）整库直迁：与 JSON 路同一个落点
  /// （HaikuoStore.importBytes 内部按 articlelistrule 全表映射），
  /// 汇总口径一致。坏库/半库由仓库报中文实因（没有规则表 /
  /// 没有可导入的规则 / 读取失败），不在这里另编。
  Future<
    ({List<({String name, String zone})> sites, List<String> siteIds})
  >
  _importHikerDb(String fileName, List<int> bytes) {
    return _importHikerBytes(
      fileName,
      bytes,
      origin: '数据库文件：$fileName',
      emptyMessage: '$fileName：海阔数据库里没有可导入的规则',
    );
  }

  Future<
    ({List<({String name, String zone})> sites, List<String> siteIds})
  >
  _importHikerBytes(
    String fileName,
    List<int> bytes, {
    required String origin,
    required String emptyMessage,
  }) async {
    final store = hikerStoreOverride ?? haikuoStore;
    final result = await store.importBytes(bytes, origin: origin);
    final programs = [...result.added, ...result.updated];
    if (programs.isEmpty) {
      throw StateError(emptyMessage);
    }
    return (
      sites: [
        for (final program in programs)
          (name: program.name, zone: '影视区'),
      ],
      siteIds: [for (final program in programs) hikerSiteIdOf(program)],
    );
  }

  /// 文件名是不是数据库扩展名（.db/.sqlite/.sqlite3）。
  bool _hasDbExtension(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.db') ||
        lower.endsWith('.sqlite') ||
        lower.endsWith('.sqlite3');
  }

  /// 海阔备份压缩包（.zip）：走 zip 接缝的字节版入口（内部
  /// 落临时文件转路径路，流式解压、先库后散件、中文汇总都
  /// 在接缝里）。不是 zip 返回 null 让原链照旧；是 zip 没导
  /// 成抛接缝的中文实因，由批量汇总按失败记账，不在这里另编。
  Future<
    ({List<({String name, String zone})> sites, List<String> siteIds})?
  >
  _importHikerZip(String fileName, List<int> bytes) async {
    final outcome = await importHikerZipBytes(
      bytes,
      sourceName: fileName,
      store: hikerStoreOverride ?? haikuoStore,
    );
    if (outcome == null) return null;
    if (!outcome.ok) throw StateError(outcome.message);
    return (
      sites: [
        for (final program in outcome.programs)
          (name: program.name, zone: '影视区'),
      ],
      siteIds: outcome.siteIds,
    );
  }

  Future<List<SourceEntry>> _importOne(
    LocalImportKind kind,
    String base,
    String fileName,
    String text,
  ) async {
    final registry = SourceRegistry.instance;
    switch (kind) {
      case LocalImportKind.py:
        return [
          await registry.addPyImport(base, text, fileBaseName: base),
        ];
      case LocalImportKind.js:
        return [await registry.addJsImport(base, text)];
      case LocalImportKind.jsonLegado:
        return await registry.addLegadoImport(text);
      case LocalImportKind.jsonTvbox:
        final parent = await registry.addLocalTvboxConfig(
          text,
          fileName: fileName,
        );
        // 父条目是配置容器，子站才是可播的站：汇总里父子都列出来，
        // 子站按登记表里 remoteConfigId == 父条目 id 找回。
        final children = [
          for (final entry in registry.custom)
            if (entry.extra['remoteConfigId'] == parent.id) entry,
        ];
        return [parent, ...children];
      case LocalImportKind.jsonXbpq:
        return [await registry.addXbpqImport(base, text)];
      case LocalImportKind.jsonHiker:
        // 海阔规则不进登记表（它在海阔仓库里，条目 id 带 hiker: 前缀），
        // 由 importPickedFiles 里的分支直接落账，不走这里。
        throw StateError('海阔规则文件应走海阔导入链，不进站源登记表');
      case LocalImportKind.html:
        return [
          await registry.addHtmlImport(base, text, fileBaseName: base),
        ];
    }
  }

  /// 文件名去目录、去扩展名：'a/b/c.py' → 'c'，作默认站名与
  /// 落盘文件名前缀。
  String _fileBase(String name) {
    final base = name.split('/').last.split('\\').last;
    final dot = base.lastIndexOf('.');
    return dot > 0 ? base.substring(0, dot) : base;
  }
}
