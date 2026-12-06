import 'haikuo_program.dart';
import 'haikuo_store.dart';
import 'hiker_sites.dart';

/// 海阔原版规则库（.db）文件导入的共享接缝（整库直迁）。
///
/// 好几条「拿一个本地文件进来」的链都会撞见 .db：外部打开、
/// 数据库管理页/站源管理页的数据库文件选择、女优库统一分发。
/// 那些链默认把 .db 当女优库认，海阔原版备份库（表
/// articlelistrule）会被认错或拒掉。这里收一处判路：
///
/// - 不是 SQLite、或 SQLite 里没有 articlelistrule 表 → 返回
///   null，调用方照旧走原链（女优库等别人的文件不抢）；
/// - 是海阔库 → 整库经 [HaikuoStore.importBytes] 直迁（行 →
///   规则全字段映射、同名原位替换都在仓库里），返回中文结果
///   （成功条数＋站名，或失败实因），调用方只管呈现。
///
/// [store] 仅测试注入用，默认全 App 共用仓库。
Future<({bool ok, String message, List<String> siteIds})?>
tryImportHikerDbFile({
  required String path,
  required String sourceName,
  HaikuoStore? store,
}) async {
  final target = store ?? haikuoStore;
  // 先按路径轻探（只查表名）：撞见 GB 级女优库时不整份读盘。
  if (!await target.isHikerRuleDatabasePath(path)) return null;
  // 导入也走按路径路（仓库只读打开原文件取行）：大备份库整份
  // 读字节会在这里爆内存，字节版只留给手里已经有字节的链。
  try {
    final result = await target.importDbFile(
      path,
      origin: '数据库文件：$sourceName',
    );
    return _dbImportOutcome(result, sourceName: sourceName);
  } on HaikuoFormatException catch (e) {
    return (ok: false, message: e.message, siteIds: const <String>[]);
  } catch (_) {
    return (
      ok: false,
      message: '「$sourceName」导入失败：数据库读取异常',
      siteIds: const <String>[],
    );
  }
}

/// 导入结果 → 汇总文案（路径版与字节版共用）：导成几个、站名
/// 列前 5 个、同名替换单独点名；零条按失败报实因。
({bool ok, String message, List<String> siteIds}) _dbImportOutcome(
  HaikuoImportResult result, {
  required String sourceName,
}) {
  final programs = [...result.added, ...result.updated];
  if (programs.isEmpty) {
    return (
      ok: false,
      message: '「$sourceName」是海阔规则库，但里面没有可导入的规则',
      siteIds: const <String>[],
    );
  }
  const shownMax = 5;
  final names = programs.take(shownMax).map((p) => p.name).join('、');
  final tail = programs.length > shownMax ? '等共 ${programs.length} 个' : '';
  return (
    ok: true,
    message:
        '已从海阔数据库导入 ${programs.length} 个规则：$names$tail'
        '${result.replacedNames.isEmpty ? '' : '；已替换同名规则 ${result.replacedNames.join('、')}'}',
    siteIds: [for (final program in programs) hikerSiteIdOf(program)],
  );
}

/// [tryImportHikerDbFile] 的字节版（已有字节的链直接用，
/// 免得多读一次盘）。
Future<({bool ok, String message, List<String> siteIds})?>
tryImportHikerDbBytes(
  List<int> bytes, {
  required String sourceName,
  HaikuoStore? store,
}) async {
  final target = store ?? haikuoStore;
  if (!await target.isHikerRuleDatabase(bytes)) return null;
  try {
    final result = await target.importBytes(bytes, origin: '数据库文件：$sourceName');
    return _dbImportOutcome(result, sourceName: sourceName);
  } on HaikuoFormatException catch (e) {
    return (ok: false, message: e.message, siteIds: const <String>[]);
  } catch (_) {
    return (
      ok: false,
      message: '「$sourceName」导入失败：数据库读取异常',
      siteIds: const <String>[],
    );
  }
}
