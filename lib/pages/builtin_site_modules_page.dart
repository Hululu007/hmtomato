import 'package:flutter/material.dart';

import '../services/builtin_site_module_import.dart';
import '../services/builtin_site_modules.dart';
import '../widgets/series_detail/moyi_detail_theme.dart';
import '../widgets/xp/xp_dialog.dart';

/// 内置站点模块管理（2026-12-08 用户令）：
///
/// 「内置站点卸载要直接从内部删除，也能从外部安装、更新、替换。」
///
/// 这一页就是那个「内部」：一个站 = 一个模块文件，删掉就是真删；也能从
/// 手机里选 json / zip 装进来（同 id 覆盖更新），或把装好的导出带走。
class BuiltinSiteModulesPage extends StatefulWidget {
  const BuiltinSiteModulesPage({super.key});

  @override
  State<BuiltinSiteModulesPage> createState() => _BuiltinSiteModulesPageState();
}

class _BuiltinSiteModulesPageState extends State<BuiltinSiteModulesPage> {
  bool _busy = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    BuiltinSiteModules.revision.addListener(_onRevision);
  }

  @override
  void dispose() {
    BuiltinSiteModules.revision.removeListener(_onRevision);
    super.dispose();
  }

  void _onRevision() {
    if (mounted) setState(() {});
  }

  /// 列表 = 随包快照里的全部模块 + 用户从外部装进来的站（快照里没有的）。
  List<BuiltinSiteModule> get _rows {
    final out = <BuiltinSiteModule>[...BuiltinSiteModules.bundled];
    final known = {for (final module in out) module.id};
    for (final module in BuiltinSiteModules.all) {
      if (!known.contains(module.id)) out.add(module);
    }
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return out;
    return [
      for (final module in out)
        if (module.name.toLowerCase().contains(query) ||
            module.id.toLowerCase().contains(query))
          module,
    ];
  }

  void _snack(String text) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _import() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await BuiltinSiteModuleImport.pickAndInstall();
      if (!mounted) return;
      if (result == null) return;
      _snack(result.summary);
    } catch (e) {
      if (mounted) _snack('安装失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export({List<String>? ids}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final file = await BuiltinSiteModuleImport.exportInstalled(ids: ids);
      final shared = await BuiltinSiteModuleImport.share(file);
      if (!mounted) return;
      _snack(shared ? '已导出，分享面板已打开' : '已导出到 ${file.path}');
    } catch (e) {
      if (mounted) _snack('导出失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmUninstall(BuiltinSiteModule module) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => XpAlertDialog(
        title: const Text('删除站点模块'),
        content: Text(
          '「${module.name}」会从站表里真删掉（模块文件一并删除），重启不会回来。\n'
          '以后要恢复，可以在这里点安装，或从外部导入模块文件。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      if (BuiltinSiteModules.isInstalledBundled(module.id)) {
        await BuiltinSiteModules.uninstall(module.id);
      } else {
        await BuiltinSiteModules.uninstallExternal(module.id);
      }
      if (mounted) _snack('已删除「${module.name}」');
    } catch (e) {
      if (mounted) _snack('删除失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _install(BuiltinSiteModule module) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ok = await BuiltinSiteModules.install(module.id);
      if (mounted) {
        _snack(ok ? '已安装「${module.name}」' : '随包清单里没有这份模块');
      }
    } catch (e) {
      if (mounted) _snack('安装失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreAll() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await BuiltinSiteModules.setAllInstalled(true);
      if (mounted) _snack('已恢复全部内置站点模块');
    } catch (e) {
      if (mounted) _snack('恢复失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final installed = BuiltinSiteModules.all.length;
    final total = BuiltinSiteModules.bundled.length;
    return MoyiPageBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('内置站点模块'),
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          foregroundColor: Colors.white,
          actions: [
            IconButton(
              tooltip: '导出全部',
              onPressed: _busy ? null : () => _export(),
              icon: const Icon(Icons.ios_share_outlined, size: 20),
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '已装 $installed / 共有 $total 个模块。'
                      '删除是真删（模块文件一起删），可随时装回或从文件导入。',
                      style: TextStyle(
                        color: moyiMutedOnDark,
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _import,
                      icon: const Icon(Icons.file_open_outlined, size: 18),
                      label: const Text('从文件安装'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _busy ? null : _restoreAll,
                    child: const Text('全部恢复'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                onChanged: (value) => setState(() => _query = value),
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜站点名或 id',
                  hintStyle: TextStyle(color: moyiMutedOnDark, fontSize: 13),
                  prefixIcon: Icon(
                    Icons.search,
                    size: 18,
                    color: moyiMutedOnDark,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: rows.isEmpty
                  ? Center(
                      child: Text(
                        '没有匹配的模块',
                        style: TextStyle(color: moyiMutedOnDark),
                      ),
                    )
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final module = rows[index];
                        final installedNow = BuiltinSiteModules.contains(
                          module.id,
                        );
                        final external = !BuiltinSiteModules.isInstalledBundled(
                          module.id,
                        );
                        return ListTile(
                          dense: true,
                          title: Text(
                            module.name,
                            style: TextStyle(color: moyiBodyOnDark),
                          ),
                          subtitle: Text(
                            [
                              installedNow ? '已安装' : '未安装',
                              if (external) '外部导入',
                              if (module.version.isNotEmpty)
                                'v${module.version}',
                              module.isShortZone ? '短剧区' : '影视区',
                              if (module.bridge != 'core') '桥 ${module.bridge}',
                            ].join(' · '),
                            style: TextStyle(
                              color: moyiMutedOnDark,
                              fontSize: 12,
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (installedNow)
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _export(ids: [module.id]),
                                  child: const Text('导出'),
                                ),
                              TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => installedNow
                                          ? _confirmUninstall(module)
                                          : _install(module),
                                style: TextButton.styleFrom(
                                  foregroundColor: installedNow
                                      ? Colors.redAccent
                                      : moyiGold,
                                ),
                                child: Text(installedNow ? '删除' : '安装'),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
